------------------------------------------------------------------------------
--                                                                          --
--                                 GNATtest                                 --
--                                                                          --
--                     Copyright (C) 2026, AdaCore                          --
--                                                                          --
-- GNATtest  is  free  software; you  can  redistribute  it  and/or  modify --
-- it  under  terms of the  GNU  General  Public  License  as  published by --
-- the Free Software Foundation;  either version 3, or (at your option) any --
-- later version. This software  is distributed in the hope that it will be --
-- useful but  WITHOUT  ANY  WARRANTY; without even the implied warranty of --
-- MERCHANTABILITY  or  FITNESS  FOR A PARTICULAR PURPOSE.                  --
--                                                                          --
------------------------------------------------------------------------------

with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;

with GNAT.OS_Lib;
with GNAT.SHA1;

with Interfaces.C; use Interfaces.C;
with Interfaces.C.Strings;
with System;

with Clang.CX_Diagnostic;
with Clang.CX_File;
with Clang.CX_Source_Location;
with Clang.Index; use Clang.Index;

with Utils.Tool_Names;

package body Test.Skeleton.C is

   Begin_Marker : constant String := "// BEGIN GENERATED CODE -- DO NOT EDIT";
   End_Marker   : constant String := "// END GENERATED CODE";
   Hash_Tag     : constant String := "// function-hash: ";
   Source_Tag   : constant String := "// source: ";
   Sig_Tag      : constant String := "// signature: ";
   Stale_Tag    : constant String := "// stale:";

   Register_Begin : constant String :=
     "// BEGIN GENERATED REGISTRATION -- DO NOT EDIT";
   Register_End   : constant String := "// END GENERATED REGISTRATION";
   --  The registration block that Test.Harness writes at the end of a test
   --  file, and rewrites after every generation

   ---------------------
   -- Function record --
   ---------------------

   type Function_Info is record
      Name : Unbounded_String;
      Line : Natural := 0;
      --  Physical line in the C source, even after a #line directive

      Signature : Unbounded_String;
      --  Written C signature used in the marker and as input to the hash

      Hash : Unbounded_String;
      --  Matches this definition to its test when the source lines move
   end record;

   package Function_Vectors is new
     Ada.Containers.Vectors (Positive, Function_Info);

   ----------------------
   -- Section parsing  --
   ----------------------

   --  The example shortens the BEGIN markers
   --
   --    test_calc.c                            Parsed field
   --    /* Tests for calc */                   Leading
   --    // BEGIN GENERATED CODE
   --    #include "gnattest_unity.h"
   --    // END GENERATED CODE
   --    #include "test_helpers.h"              Sections (1).User_Body
   --    // BEGIN GENERATED CODE
   --    // function-hash: defdb6caa5ad1342     Sections (2).Hash
   --    // END GENERATED CODE
   --    TEST(calc, add) {                      Sections (2).User_Body
   --        TEST_ASSERT_EQUAL(3, add(1, 2));
   --    }
   --
   --  The extra include is the prelude tail. Its section has an empty hash.
   --  The next section holds the hash for add, so its test follows the same
   --  function when GNATtest regenerates the markers.

   type Existing_Section is record
      Hash      : Unbounded_String;  --  Empty for the prelude
      User_Body : Unbounded_String;
      --  Editable text following the END marker, up to the next block or EOF

      Was_Stale : Boolean := False;
      --  A previous run already commented out User_Body
   end record;

   package Section_Vectors is new
     Ada.Containers.Vectors (Positive, Existing_Section);

   package Hash_To_Index is new
     Ada.Containers.Indefinite_Hashed_Maps
       (Key_Type        => String,
        Element_Type    => Positive,
        Hash            => Ada.Strings.Hash,
        Equivalent_Keys => "=");

   -----------------------
   -- C unit identity --
   -----------------------

   function Sanitize_Ident (S : String) return String;
   --  S with every character invalid in a C identifier replaced by '_'. A
   --  leading digit or an empty result is prefixed with '_'.

   function Unit_Identity (Source_Path : String) return String;
   --  Use the source stem as both the Unity suite name and the test file stem

   --------------------
   -- Sanitize_Ident --
   --------------------

   function Sanitize_Ident (S : String) return String is
      R : String := S;
   begin
      for C of R loop
         if C not in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' then
            C := '_';
         end if;
      end loop;
      if R'Length = 0 then
         return "_";
      elsif R (R'First) in '0' .. '9' then
         return '_' & R;
      else
         return R;
      end if;
   end Sanitize_Ident;

   function Unit_Identity (Source_Path : String) return String
   is (Sanitize_Ident (Ada.Directories.Base_Name (Source_Path)));

   --------------------------
   -- Visitor shared state --
   --------------------------

   --  Walk_TU sets up this state before libclang calls Visit. Concurrent
   --  calls to Process_Source would mix definitions from different files.

   Walk_File : Unbounded_String;
   --  Source basename used to filter out definitions from included headers

   Walk_Funcs : Function_Vectors.Vector;
   --  Definitions collected by Visit during the current Walk_TU call

   function Compute_Hash (Basename, Name, Signature : String) return String;
   --  Match a function to its editable test across changes in line number

   function Build_Signature (C : Cursor_T) return String;
   --  Build the signature used in the marker and hash. Keep the written
   --  types and omit parameter names. A macro that supplies the function
   --  name is recorded as invoked.

   function Cursor_Filename (C : Cursor_T) return String;
   --  Return the file at the macro expansion site, or an empty string if
   --  the cursor has no file.

   function Location_Line
     (Loc : Clang.CX_Source_Location.Source_Location_T) return Natural;
   --  Return the physical source line at the macro expansion site

   function Cursor_Line (C : Cursor_T) return Natural;
   --  Return the line recorded in the function's source marker

   function Body_Has_TEST (Body_Text : String) return Boolean;
   --  Look for the literal "TEST(" to decide whether to warn about a missing
   --  test. The user body is kept either way.

   function Default_Body (Suite, Test_Name : String) return String;
   --  Give a new test a failing assertion until the user implements it

   function Trim_Trailing_Blanks (S : String) return String;
   --  Strip whitespace at the end of a section before writing its separator

   function Comment_Out (S : String) return String;
   --  Disable a stale test by prefixing each nonempty line with "// "

   function Resource_Dir return String;
   --  The directory of clang's builtin headers (stddef.h...) installed with
   --  gnattest, or "". libclang, linked into gnattest, cannot find it itself.

   procedure Walk_TU
     (Path    : String;
      Funcs   : out Function_Vectors.Vector;
      Args    : Test.Common.String_Lists.List;
      Success : out Boolean);
   --  Collect externally visible function definitions in Path. Return an empty
   --  list and set Success to False if libclang reports a parse error.

   procedure Read_Existing_Sections
     (Path        : String;
      Sections    : out Section_Vectors.Vector;
      Leading     : out Unbounded_String;
      Has_Markers : out Boolean;
      Damaged_At  : out Natural);
   --  Save the text before the first marker in Leading and the editable text
   --  after each marker in Sections. Has_Markers identifies generated files.
   --  Damaged_At gives the first damaged line, or zero on success.

   procedure Emit_Prelude
     (F           : in out Ada.Text_IO.File_Type;
      Source_Path : String;
      Clang_Args  : Test.Common.String_Lists.List);
   --  Write the generated include block at the start of the test file

   procedure Emit_Function_Sec
     (F         : in out Ada.Text_IO.File_Type;
      Info      : Function_Info;
      Basename  : String;
      Test_Body : String);
   --  Write a fresh marker for Info, followed by its editable test body

   ------------------
   -- Compute_Hash --
   ------------------

   function Compute_Hash (Basename, Name, Signature : String) return String is
      Full : constant String :=
        GNAT.SHA1.Digest (Basename & ":" & Name & ":" & Signature);
   begin
      return Full (Full'First .. Full'First + 15);
   end Compute_Hash;

   function Expansion_Location
     (TU  : Translation_Unit_T;
      Loc : Clang.CX_Source_Location.Source_Location_T)
      return Clang.CX_Source_Location.Source_Location_T;
   --  Use the macro call site instead of its definition when tokenizing

   ------------------------
   -- Expansion_Location --
   ------------------------

   function Expansion_Location
     (TU  : Translation_Unit_T;
      Loc : Clang.CX_Source_Location.Source_Location_T)
      return Clang.CX_Source_Location.Source_Location_T
   is
      File   : aliased Clang.CX_File.File_T;
      Offset : aliased unsigned;
   begin
      Clang.CX_Source_Location.Get_Expansion_Location
        (Loc, File'Address, null, null, Offset'Access);
      return Get_Location_For_Offset (TU, File, Offset);
   end Expansion_Location;

   function Spelling_Of
     (C : Cursor_T; Upto : String; Skip : String) return String;
   --  Read the cursor's tokens up to, but excluding, the first Upto token.
   --  An empty Upto reads to the end of the cursor. Skip omits the first
   --  token with that spelling, typically a parameter name.

   -----------------
   -- Spelling_Of --
   -----------------

   function Spelling_Of
     (C : Cursor_T; Upto : String; Skip : String) return String
   is
      use Clang.CX_Source_Location;

      TU      : constant Translation_Unit_T := Cursor_Get_Translation_Unit (C);
      Extent  : constant Source_Range_T := Get_Cursor_Extent (C);
      Toks    : System.Address;
      N       : aliased unsigned := 0;
      Buf     : Unbounded_String;
      Prev    : Unbounded_String;
      Skipped : Boolean := False;

      function Is_Specifier (S : String) return Boolean
      is (S in "extern" | "inline" | "__inline" | "__inline__" | "_Noreturn");
      --  Omit storage and function specifiers from the return type
   begin
      --  A macro extent can start in its definition and include unrelated
      --  directives. Recovery rewrites those directives, changing the hash.

      Tokenize
        (TU,
         Get_Range
           (Expansion_Location (TU, Get_Range_Start (Extent)),
            Expansion_Location (TU, Get_Range_End (Extent))),
         Toks'Address,
         N'Access);
      if N = 0 then
         return "";
      end if;

      declare
         type Token_Array is array (1 .. Natural (N)) of aliased Token_T
         with Convention => C;
         Tokens : Token_Array
         with Import, Address => Toks;
      begin
         for T of Tokens loop
            declare
               S : constant String := Get_Token_Spelling (TU, T);
            begin
               exit when Upto /= "" and then S = Upto;
               if Get_Token_Kind (T) = Token_Comment then
                  null;
               elsif not Skipped and then S = Skip then
                  Skipped := True;
               elsif Upto = "" or else not Is_Specifier (S) then
                  --  No space inside brackets, before a comma or between
                  --  stars: "char **", "int [N]"
                  if Length (Buf) > 0
                    and then S not in ")" | "]" | ","
                    and then To_String (Prev) not in "(" | "["
                    and then not (S = "*" and then To_String (Prev) = "*")
                  then
                     Append (Buf, ' ');
                  end if;
                  Append (Buf, S);
                  Prev := To_Unbounded_String (S);
               end if;
            end;
         end loop;
         Dispose_Tokens (TU, Tokens (1)'Access, N);
      end;
      return To_String (Buf);
   end Spelling_Of;

   ---------------------
   -- Build_Signature --
   ---------------------

   function Build_Signature (C : Cursor_T) return String is
      Name        : constant String := Get_Cursor_Spelling (C);
      Result_Type : constant String :=
        Spelling_Of (C, Upto => Name, Skip => "");
      Buf         : Unbounded_String;
      N           : constant int := Cursor_Get_Num_Arguments (C);
   begin
      --  When a macro supplies the function name, its invocation is the
      --  written declaration. Do not reconstruct a prototype from its args.

      if Clang.CX_Source_Location.Equal_Locations
           (Get_Cursor_Location (C),
            Expansion_Location
              (Cursor_Get_Translation_Unit (C), Get_Cursor_Location (C)))
        = 0
      then
         return Spelling_Of (C, Upto => "{", Skip => "");
      end if;

      if Result_Type = "" then
         return "";
      end if;
      Append (Buf, Result_Type);
      if Result_Type (Result_Type'Last) /= '*' then
         Append (Buf, ' ');
      end if;
      Append (Buf, Name);
      Append (Buf, '(');
      if N <= 0 then
         Append (Buf, "void");
      else
         for I in 0 .. N - 1 loop
            if I > 0 then
               Append (Buf, ", ");
            end if;
            declare
               Param : constant Cursor_T :=
                 Cursor_Get_Argument (C, unsigned (I));
            begin
               Append
                 (Buf,
                  Spelling_Of
                    (Param, Upto => "", Skip => Get_Cursor_Spelling (Param)));
            end;
         end loop;
      end if;
      if Cursor_Is_Variadic (C) then
         Append (Buf, ", ...");
      end if;
      Append (Buf, ')');
      return To_String (Buf);
   end Build_Signature;

   ---------------------
   -- Cursor_Filename --
   ---------------------

   function Cursor_Filename (C : Cursor_T) return String is
      use type Clang.CX_File.File_T;
      File   : aliased Clang.CX_File.File_T;
      Line   : aliased unsigned;
      Col    : aliased unsigned;
      Offset : aliased unsigned;
   begin
      Clang.CX_Source_Location.Get_Expansion_Location
        (Location => Get_Cursor_Location (C),
         File     => File'Address,
         Line     => Line'Access,
         Column   => Col'Access,
         Offset   => Offset'Access);
      return
        (if File = Clang.CX_File.File_T (System.Null_Address)
         then ""
         else Clang.CX_File.Get_File_Name (File));
   end Cursor_Filename;

   -------------------
   -- Location_Line --
   -------------------

   function Location_Line
     (Loc : Clang.CX_Source_Location.Source_Location_T) return Natural
   is
      File   : aliased Clang.CX_File.File_T;
      Line   : aliased unsigned;
      Col    : aliased unsigned;
      Offset : aliased unsigned;
   begin
      Clang.CX_Source_Location.Get_Expansion_Location
        (Location => Loc,
         File     => File'Address,
         Line     => Line'Access,
         Column   => Col'Access,
         Offset   => Offset'Access);
      return Natural (Line);
   end Location_Line;

   -----------------
   -- Cursor_Line --
   -----------------

   function Cursor_Line (C : Cursor_T) return Natural
   is (Location_Line (Get_Cursor_Location (C)));

   function Visit
     (Cursor : Cursor_T; Parent : Cursor_T; Client_Data : Client_Data_T)
      return Child_Visit_Result_T
   with Convention => C;
   --  Collect definitions callable from the test file for the current C unit

   -----------
   -- Visit --
   -----------

   function Visit
     (Cursor : Cursor_T; Parent : Cursor_T; Client_Data : Client_Data_T)
      return Child_Visit_Result_T
   is
      pragma Unreferenced (Parent, Client_Data);
   begin
      --  Only definitions with external linkage: the test file is another
      --  translation unit and can call nothing else. A prototype, of this
      --  unit's function or of another's, gets no test, and neither does a
      --  function made static by an earlier declaration. A translation unit
      --  defines a function once, so there is no duplicate to drop.

      if Get_Cursor_Kind (Cursor) = Cursor_Function_Decl
        and then Is_Cursor_Definition (Cursor)
        and then Get_Cursor_Linkage (Cursor) = Linkage_External
      then
         declare
            Filename : constant String := Cursor_Filename (Cursor);
         begin
            --  Skip declarations from #included headers - only keep those
            --  whose presumed location resolves to the file we're parsing.
            if Filename /= ""
              and then
                Ada.Directories.Simple_Name (Filename) = To_String (Walk_File)
            then
               declare
                  Name : constant String := Get_Cursor_Spelling (Cursor);
                  Sig  : constant String := Build_Signature (Cursor);
                  Info : Function_Info;
               begin
                  Info.Name := To_Unbounded_String (Name);
                  Info.Line := Cursor_Line (Cursor);
                  Info.Signature := To_Unbounded_String (Sig);
                  Info.Hash :=
                    To_Unbounded_String
                      (Compute_Hash
                         (Basename  => To_String (Walk_File),
                          Name      => Name,
                          Signature => Sig));

                  if Sig /= "" then
                     Walk_Funcs.Append (Info);
                  end if;
               end;
            end if;
         end;
      end if;
      return Child_Visit_Continue;
   end Visit;

   ------------------
   -- Resource_Dir --
   ------------------

   function Resource_Dir return String is
      use Ada.Directories;
      Prefix : constant String :=
        Containing_Directory
          (Containing_Directory (Utils.Tool_Names.Full_Tool_Name));
      Clang  : constant String :=
        Compose (Compose (Compose (Prefix, "share"), "gnattest"), "clang");
   begin
      return (if Exists (Clang) then Clang else "");
   end Resource_Dir;

   -------------
   -- Walk_TU --
   -------------

   procedure Walk_TU
     (Path    : String;
      Funcs   : out Function_Vectors.Vector;
      Args    : Test.Common.String_Lists.List;
      Success : out Boolean)
   is
      use Clang.CX_Diagnostic;
      Idx     : constant Index_T :=
        Create_Index
          (Exclude_Declarations_From_PCH => 0, Display_Diagnostics => 0);
      TU      : Translation_Unit_T;
      Discard : unsigned;

      function All_Args return Test.Common.String_Lists.List;
      --  Prepend the bundled header search path to the project's arguments

      --------------
      -- All_Args --
      --------------

      function All_Args return Test.Common.String_Lists.List is
         Dir    : constant String := Resource_Dir;
         Result : Test.Common.String_Lists.List;
      begin
         if Dir /= "" then
            Result.Append ("-resource-dir");
            Result.Append (Dir);
         end if;
         for A of Args loop
            Result.Append (A);
         end loop;
         return Result;
      end All_Args;

      Parse_Args : constant Test.Common.String_Lists.List := All_Args;
      N_Args     : constant Natural := Natural (Parse_Args.Length);
      C_Args     :
        array (1 .. Natural'Max (1, N_Args))
        of aliased Interfaces.C.Strings.chars_ptr :=
          (others => Interfaces.C.Strings.Null_Ptr);
   begin
      Walk_File := To_Unbounded_String (Ada.Directories.Simple_Name (Path));
      Walk_Funcs.Clear;
      Funcs.Clear;
      Success := False;

      declare
         I : Positive := 1;
      begin
         for Arg of Parse_Args loop
            C_Args (I) := Interfaces.C.Strings.New_String (Arg);
            I := I + 1;
         end loop;
      end;

      TU :=
        Parse_Translation_Unit
          (C_Idx                 => Idx,
           Source_Filename       => Path,
           Command_Line_Args     =>
             (if N_Args = 0 then System.Null_Address else C_Args (1)'Address),
           Num_Command_Line_Args => int (N_Args),
           Unsaved_Files         => null,
           Num_Unsaved_Files     => 0,
           Options               => 0);

      for A of C_Args loop
         Interfaces.C.Strings.Free (A);
      end loop;

      if TU = null then
         Test.Common.Report_Err
           ("gnattest (c): could not parse C source: " & Path);
         Dispose_Index (Idx);
         return;
      end if;

      Success := True;
      declare
         N : constant unsigned := Get_Num_Diagnostics (TU);
      begin
         for I in 1 .. N loop
            declare
               Diag : constant Diagnostic_T := Get_Diagnostic (TU, I - 1);
            begin
               if Get_Diagnostic_Severity (Diag)
                  in Diagnostic_Error | Diagnostic_Fatal
               then
                  Success := False;
                  Test.Common.Report_Err
                    ("(c) "
                     & Format_Diagnostic
                         (Diag, Default_Diagnostic_Display_Options));
               end if;
               Dispose_Diagnostic (Diag);
            end;
         end loop;
      end;

      if Success then
         Discard :=
           Visit_Children
             (Parent      => Get_Translation_Unit_Cursor (TU),
              Visitor     => Visit'Access,
              Client_Data => Client_Data_T (System.Null_Address));
         Funcs := Walk_Funcs;

      end if;

      Dispose_Translation_Unit (TU);
      Dispose_Index (Idx);
      Walk_Funcs.Clear;
   end Walk_TU;

   ----------------------------
   -- Read_Existing_Sections --
   ----------------------------

   procedure Read_Existing_Sections
     (Path        : String;
      Sections    : out Section_Vectors.Vector;
      Leading     : out Unbounded_String;
      Has_Markers : out Boolean;
      Damaged_At  : out Natural)
   is
      use Ada.Text_IO;
      F           : File_Type;
      Line_No     : Natural := 0;
      In_Block    : Boolean := False;
      In_Register : Boolean := False;
      --  Generated test registration is skipped when reading editable text

      Cur_Hash  : Unbounded_String;
      Cur_Body  : Unbounded_String;
      Cur_Stale : Boolean := False;
      Have_Sec  : Boolean := False;
      --  Before the first BEGIN marker, Cur_Body belongs to Leading

      procedure Flush;
      --  Save the text preceding the first marker in Leading and append each
      --  subsequent section in file order.

      -----------
      -- Flush --
      -----------

      procedure Flush is
         Sec : Existing_Section;
      begin
         if Have_Sec then
            Sec.Hash := Cur_Hash;
            Sec.User_Body := Cur_Body;
            Sec.Was_Stale := Cur_Stale;
            Sections.Append (Sec);
         else
            --  Content before the first BEGIN marker: a user file header
            --  comment, includes, helpers... Preserved, not dropped.
            Leading := Cur_Body;
         end if;
         Cur_Hash := Null_Unbounded_String;
         Cur_Body := Null_Unbounded_String;
         Cur_Stale := False;
         Have_Sec := True;
      end Flush;

   begin
      Sections.Clear;
      Leading := Null_Unbounded_String;
      Has_Markers := False;
      Damaged_At := 0;

      if not Ada.Directories.Exists (Path) then
         return;
      end if;

      Open (F, In_File, Path);
      while not End_Of_File (F) loop
         declare
            Line     : constant String := Get_Line (F);
            Stripped : constant String :=
              Ada.Strings.Fixed.Trim (Line, Ada.Strings.Both);
         begin
            Line_No := Line_No + 1;

            --  A generated block holds only comments, and includes for the
            --  prelude. Anything else, or a BEGIN before the END, means an
            --  END marker was damaged: what follows it would be taken for
            --  generated and dropped.

            if In_Block
              and then Damaged_At = 0
              and then
                (Stripped = Begin_Marker
                 or else
                   (Stripped'Length > 0
                    and then Ada.Strings.Fixed.Index (Stripped, "//") /= 1
                    and then
                      Ada.Strings.Fixed.Index (Stripped, "#include") /= 1))
            then
               Damaged_At := Line_No;
            end if;

            if Stripped = Register_Begin then
               In_Register := True;
            elsif Stripped = Register_End then
               In_Register := False;
            elsif In_Register then
               null;
            elsif Stripped = Begin_Marker then
               --  Closing the previous (user-body) accumulation
               Has_Markers := True;
               Flush;
               In_Block := True;
               Cur_Hash := Null_Unbounded_String;
            elsif Stripped = End_Marker then
               In_Block := False;
            elsif In_Block then
               --  Inside a marker block: pull out the hash if present, and
               --  remember whether the block was already flagged stale.
               declare
                  Idx : constant Natural :=
                    Ada.Strings.Fixed.Index (Stripped, Hash_Tag);
               begin
                  if Idx /= 0 then
                     Cur_Hash :=
                       To_Unbounded_String
                         (Ada.Strings.Fixed.Trim
                            (Stripped (Idx + Hash_Tag'Length .. Stripped'Last),
                             Ada.Strings.Both));
                  elsif Ada.Strings.Fixed.Index (Stripped, Stale_Tag) /= 0 then
                     Cur_Stale := True;
                  end if;
               end;
            else
               --  Outside any marker block: user body
               Append (Cur_Body, Line);
               Append (Cur_Body, ASCII.LF);
            end if;
         end;
      end loop;
      Close (F);

      if In_Block and then Damaged_At = 0 then
         Damaged_At := Line_No;
      end if;

      --  Final flush

      Flush;
   end Read_Existing_Sections;

   -------------------
   -- Body_Has_TEST --
   -------------------

   function Body_Has_TEST (Body_Text : String) return Boolean is
      use Ada.Strings.Fixed;
   begin
      return Index (Body_Text, "TEST(") /= 0;
   end Body_Has_TEST;

   ------------------
   -- Default_Body --
   ------------------

   function Default_Body (Suite, Test_Name : String) return String is
   begin
      return
        "TEST("
        & Suite
        & ", "
        & Test_Name
        & ") {"
        & ASCII.LF
        & "    TEST_FAIL_MESSAGE(""Test not implemented."");"
        & ASCII.LF
        & "}"
        & ASCII.LF;
   end Default_Body;

   ------------------
   -- Emit_Prelude --
   ------------------

   procedure Emit_Prelude
     (F           : in out Ada.Text_IO.File_Type;
      Source_Path : String;
      Clang_Args  : Test.Common.String_Lists.List)
   is
      Header : constant String :=
        Ada.Directories.Base_Name (Source_Path) & ".h";

      function Header_Reachable return Boolean;
      --  True when <stem>.h sits next to the source or in one of the -I
      --  include directories passed to libclang. Those directories are on the
      --  harness build's include path too, so a bare #include resolves there.

      ----------------------
      -- Header_Reachable --
      ----------------------

      function Header_Reachable return Boolean is
         use Ada.Directories;
      begin
         if Exists (Compose (Containing_Directory (Source_Path), Header)) then
            return True;
         end if;
         for A of Clang_Args loop
            if A'Length > 2
              and then A (A'First .. A'First + 1) = "-I"
              and then Exists (Compose (A (A'First + 2 .. A'Last), Header))
            then
               return True;
            end if;
         end loop;
         return False;
      end Header_Reachable;
   begin
      Ada.Text_IO.Put_Line (F, Begin_Marker);
      Ada.Text_IO.Put_Line
        (F, "// generated by gnattest -- do not edit this block");
      Ada.Text_IO.Put_Line (F, "#include ""gnattest_unity.h""");
      if Header_Reachable then
         Ada.Text_IO.Put_Line (F, "#include """ & Header & """");
      else
         Ada.Text_IO.Put_Line
           (F, "// TODO: #include the header of the unit below this block");
      end if;
      Ada.Text_IO.Put_Line (F, End_Marker);
   end Emit_Prelude;

   -----------------------
   -- Emit_Function_Sec --
   -----------------------

   procedure Emit_Function_Sec
     (F         : in out Ada.Text_IO.File_Type;
      Info      : Function_Info;
      Basename  : String;
      Test_Body : String) is
   begin
      Ada.Text_IO.New_Line (F);
      Ada.Text_IO.Put_Line (F, Begin_Marker);
      Ada.Text_IO.Put_Line (F, Hash_Tag & To_String (Info.Hash));
      Ada.Text_IO.Put_Line
        (F,
         Source_Tag
         & Basename
         & ":"
         & Ada.Strings.Fixed.Trim
             (Natural'Image (Info.Line), Ada.Strings.Both));
      Ada.Text_IO.Put_Line (F, Sig_Tag & To_String (Info.Signature));
      Ada.Text_IO.Put_Line (F, End_Marker);
      Ada.Text_IO.Put_Line (F, Trim_Trailing_Blanks (Test_Body));
   end Emit_Function_Sec;

   --------------------------
   -- Trim_Trailing_Blanks --
   --------------------------

   function Trim_Trailing_Blanks (S : String) return String is
      Last : Natural := S'Last;
   begin
      while Last >= S'First
        and then
          (S (Last) = ASCII.LF
           or else S (Last) = ASCII.CR
           or else S (Last) = ' '
           or else S (Last) = ASCII.HT)
      loop
         Last := Last - 1;
      end loop;
      return S (S'First .. Last);
   end Trim_Trailing_Blanks;

   -----------------
   -- Comment_Out --
   -----------------

   function Comment_Out (S : String) return String is
      Buf      : Unbounded_String;
      At_Start : Boolean := True;
   begin
      for C of S loop
         if At_Start and then C /= ASCII.LF then
            Append (Buf, "// ");
         end if;
         Append (Buf, C);
         At_Start := C = ASCII.LF;
      end loop;
      return To_String (Buf);
   end Comment_Out;

   --------------------
   -- Process_Source --
   --------------------

   procedure Process_Source
     (File_Path  : String;
      Tests_Dir  : String;
      Clang_Args : Test.Common.String_Lists.List)
   is
      use GNAT.OS_Lib;

      Funcs    : Function_Vectors.Vector;
      Existing : Section_Vectors.Vector;
      Basename : constant String := Ada.Directories.Simple_Name (File_Path);
      Unit_Id  : constant String := Unit_Identity (File_Path);
      --  Names the output file and the test suite

      Out_Path : constant String :=
        Tests_Dir & Directory_Separator & "test_" & Unit_Id & ".c";
      Tmp_Path : constant String := Out_Path & ".tmp";
      F        : Ada.Text_IO.File_Type;
      Map      : Hash_To_Index.Map;
      Parsed   : Boolean;
      Leading  : Unbounded_String;
      Markers  : Boolean;
      Damaged  : Natural;
   begin
      --  Sources whose names differ only by characters invalid in a C
      --  identifier, such as foo-bar.c and foo_bar.c, would share a test
      --  file, each run commenting out the tests of the other. The first one
      --  keeps it.

      if Test.Common.C_Test_Files.Contains (Out_Path)
        and then Test.Common.C_Test_Files.Element (Out_Path) /= Basename
      then
         Test.Common.Report_Err
           ("(c) "
            & Basename
            & ": skeleton generation skipped; its test file "
            & Out_Path
            & " is already the one of "
            & Test.Common.C_Test_Files.Element (Out_Path)
            & ". Rename one of the two sources.");
         return;
      end if;

      Ada.Directories.Create_Path (Tests_Dir);
      if not Test.Common.C_Out_Dirs.Contains (Tests_Dir) then
         Test.Common.C_Out_Dirs.Append (Tests_Dir);
      end if;

      --  Record the unit as seen this run, before any refusal or parse-error
      --  return below, so Remove_Stale_Tests never mistakes a present unit's
      --  file for a stale one.

      Test.Common.C_Processed_Stems.Include (Unit_Id);
      Test.Common.C_Test_Files.Include (Out_Path, Basename);

      Walk_TU (File_Path, Funcs, Clang_Args, Parsed);

      if not Parsed then
         --  The function list is unreliable: regenerating from it would
         --  flag every existing test as stale and comment it out. Leave
         --  any existing test file untouched: the driver still runs it.
         Test.Common.Report_Err
           ("(c) "
            & Basename
            & ": skeleton generation skipped (parse errors); "
            & (if Ada.Directories.Exists (Out_Path)
               then "existing " & Out_Path & " left untouched."
               else "no test file generated."));
         return;
      end if;

      Read_Existing_Sections (Out_Path, Existing, Leading, Markers, Damaged);

      if Damaged /= 0 then
         Test.Common.Report_Err
           ("(c) "
            & Out_Path
            & ":"
            & Ada.Strings.Fixed.Trim (Damaged'Image, Ada.Strings.Both)
            & ": damaged generated marker block; refusing to regenerate the"
            & " file, which could lose test code. Restore the markers, as"
            & " gnattest writes them.");
         return;
      end if;

      if Ada.Directories.Exists (Out_Path) and then not Markers then
         --  Hand-written file (or one whose markers were removed): not
         --  ours to regenerate.
         Test.Common.Report_Err
           ("(c) "
            & Out_Path
            & " contains no generated marker block; refusing to overwrite.");
         return;
      end if;

      --  Index live functions by hash

      for I in Funcs.First_Index .. Funcs.Last_Index loop
         Map.Insert (To_String (Funcs.Element (I).Hash), I);
      end loop;

      --  Track which live functions have been emitted

      declare
         Emitted :
           array (Funcs.First_Index
                  .. Natural'Max (Funcs.First_Index, Funcs.Last_Index))
           of Boolean := (others => False);
      begin
         --  Emit to a temporary sibling and rename over the original at
         --  the end, so an interrupted run never leaves a truncated test
         --  file behind.
         --  LF line ends on every platform, so that the file is the same
         --  wherever gnattest runs
         Ada.Text_IO.Create
           (F, Ada.Text_IO.Out_File, Tmp_Path, Form => "Text_Translation=No");

         --  User content found before the first marker block, if any

         declare
            Trimmed : constant String :=
              Trim_Trailing_Blanks (To_String (Leading));
         begin
            if Trimmed'Length > 0 then
               Ada.Text_IO.Put_Line (F, Trimmed);
               Ada.Text_IO.New_Line (F);
            end if;
         end;

         --  Emit the file prelude block (always regenerated)

         Emit_Prelude (F, File_Path, Clang_Args);

         --  Walk existing sections in original order.
         --  Section index 1 is the prelude; subsequent are per-function.

         for I in Existing.First_Index .. Existing.Last_Index loop
            declare
               Sec : constant Existing_Section := Existing.Element (I);
            begin
               --  A missing prelude block, which the user replaced, leaves a
               --  function first.
               if I = Existing.First_Index and then Length (Sec.Hash) = 0 then
                  --  Prelude tail (between END of prelude marker and the
                  --  first per-function BEGIN, or EOF if none). Preserve
                  --  trailing user content but strip any pure-blank tail.
                  declare
                     Trimmed : constant String :=
                       Trim_Trailing_Blanks (To_String (Sec.User_Body));
                  begin
                     if Trimmed'Length > 0 then
                        Ada.Text_IO.Put_Line (F, Trimmed);
                     end if;
                  end;
               else
                  declare
                     H_Str : constant String := To_String (Sec.Hash);
                     B_Str : constant String := To_String (Sec.User_Body);
                  begin
                     if Map.Contains (H_Str) then
                        declare
                           I    : constant Positive := Map.Element (H_Str);
                           Info : constant Function_Info := Funcs.Element (I);
                        begin
                           if Sec.Was_Stale then
                              Test.Common.Report_Err
                                ("(c) "
                                 & Out_Path
                                 & ": function for hash "
                                 & H_Str
                                 & " reappeared; fresh skeleton emitted,"
                                 & " previous (commented) test body"
                                 & " preserved below it.");
                           elsif not Body_Has_TEST (B_Str) then
                              Test.Common.Report_Std
                                ("gnattest (c): "
                                 & Out_Path
                                 & ": marker block for hash "
                                 & H_Str
                                 & " has no TEST below it;"
                                 & " preserving anyway.");
                           end if;
                           Emit_Function_Sec
                             (F,
                              Info,
                              Basename,
                              (if Sec.Was_Stale
                               then
                                 Default_Body (Unit_Id, To_String (Info.Name))
                                 & B_Str
                               else B_Str));
                           Emitted (I) := True;
                        end;
                     else
                        --  Stale: warn, comment the test body out so the
                        --  test file keeps compiling (the function may
                        --  reappear under the same TEST name with a new
                        --  signature), and preserve it for manual review.
                        --  Bodies commented out by a previous run are
                        --  preserved as they are. Reported on the error
                        --  channel: this rewrites user code and must stay
                        --  visible under --quiet.
                        Test.Common.Report_Err
                          ("(c) "
                           & Out_Path
                           & ": stale marker block (hash "
                           & H_Str
                           & ") matches no function in "
                           & Basename
                           & (if Sec.Was_Stale
                              then "; preserving for manual review."
                              else
                                "; commenting test body out for manual"
                                & " review."));
                        Ada.Text_IO.New_Line (F);
                        Ada.Text_IO.Put_Line (F, Begin_Marker);
                        Ada.Text_IO.Put_Line (F, Hash_Tag & H_Str);
                        Ada.Text_IO.Put_Line
                          (F, Stale_Tag & " no matching function in source");
                        Ada.Text_IO.Put_Line (F, End_Marker);
                        Ada.Text_IO.Put
                          (F,
                           Trim_Trailing_Blanks
                             (if Sec.Was_Stale
                              then B_Str
                              else Comment_Out (B_Str)));
                        Ada.Text_IO.New_Line (F);
                     end if;
                  end;
               end if;
            end;
         end loop;

         --  Append new sections for functions we hadn't emitted

         for I in Funcs.First_Index .. Funcs.Last_Index loop
            if not Emitted (I) then
               Emit_Function_Sec
                 (F,
                  Funcs (I),
                  Basename,
                  Default_Body (Unit_Id, To_String (Funcs (I).Name)));
            end if;
         end loop;

         Ada.Text_IO.Close (F);

         --  Replace Out_Path with the freshly written Tmp_Path without ever
         --  leaving the destination missing or partial. It holds the user's
         --  test body, so a lost destination loses their code.

         declare
            Backup   : constant String := Out_Path & ".bak";
            Replaced : Boolean;
            Ok       : Boolean;
         begin
            --  Where rename overwrites the target (POSIX) this is one atomic
            --  step, with no instant at which Out_Path is absent.
            Rename_File (Tmp_Path, Out_Path, Replaced);

            if not Replaced and then Ada.Directories.Exists (Out_Path) then
               --  Rename will not clobber an existing target here (Windows).
               --  Move the original aside so the retry hits a free path, and
               --  keep it as a backup to roll back to if the retry fails too.
               if Ada.Directories.Exists (Backup) then
                  Ada.Directories.Delete_File (Backup);  --  stale from a crash

               end if;
               Rename_File (Out_Path, Backup, Ok);
               if Ok then
                  Rename_File (Tmp_Path, Out_Path, Replaced);
                  if Replaced then
                     Ada.Directories.Delete_File (Backup);
                  else
                     Rename_File (Backup, Out_Path, Ok);  --  restore original
                  end if;
               end if;
            end if;

            if not Replaced then
               if Ada.Directories.Exists (Tmp_Path) then
                  Ada.Directories.Delete_File (Tmp_Path);
               end if;
               Test.Common.Report_Err
                 ("gnattest (c): cannot write " & Out_Path);
            end if;
         end;
      exception
         when others =>
            if Ada.Text_IO.Is_Open (F) then
               Ada.Text_IO.Close (F);
            end if;
            if Ada.Directories.Exists (Tmp_Path) then
               Ada.Directories.Delete_File (Tmp_Path);
            end if;
            raise;
      end;
   end Process_Source;

   -----------------
   -- Note_Source --
   -----------------

   procedure Note_Source (File_Path : String) is
      Unit_Id : constant String := Unit_Identity (File_Path);
   begin
      Test.Common.C_Processed_Stems.Include (Unit_Id);
   end Note_Source;

   --  A BEGIN marker identifies files eligible for stale-test handling

   ------------------
   -- Is_Generated --
   ------------------

   function Is_Generated (Path : String) return Boolean is
      Sections    : Section_Vectors.Vector;
      Leading     : Unbounded_String;
      Has_Markers : Boolean;
      Damaged     : Natural;
   begin
      Read_Existing_Sections (Path, Sections, Leading, Has_Markers, Damaged);
      return Has_Markers;
   end Is_Generated;

   ------------------------
   -- Remove_Stale_Tests --
   ------------------------

   procedure Remove_Stale_Tests is
      use Ada.Directories;

      Stale : Test.Common.String_Lists.List;
   begin
      --  Collect first, then act: deleting during the search would mutate the
      --  directory being iterated.
      for Dir of Test.Common.C_Out_Dirs loop
         if Exists (Dir) then
            declare
               S    : Search_Type;
               Item : Directory_Entry_Type;
            begin
               Start_Search
                 (S,
                  Dir,
                  "",
                  Filter => (Ordinary_File => True, others => False));
               while More_Entries (S) loop
                  Get_Next_Entry (S, Item);
                  declare
                     Name : constant String := Simple_Name (Item);
                     Stem : constant String := Base_Name (Name);
                  begin
                     --  Only our own output basenames, test_<stem>.c, whose
                     --  stem no source produced this run.
                     if Extension (Name) = "c"
                       and then Stem'Length > 5
                       and then Stem (Stem'First .. Stem'First + 4) = "test_"
                       and then
                         not Test.Common.C_Processed_Stems.Contains
                               (Stem (Stem'First + 5 .. Stem'Last))
                     then
                        Stale.Append (Full_Name (Item));
                     end if;
                  end;
               end loop;
               End_Search (S);
            end;
         end if;
      end loop;

      for Path of Stale loop
         if Is_Generated (Path) then
            --  Renamed rather than deleted: it may hold hand-written cases,
            --  and the unit may only be out of this run, in a tests directory
            --  that other projects share.
            declare
               Archive : Unbounded_String :=
                 To_Unbounded_String (Path & ".stale");
               Number  : Natural := 0;
            begin
               while Exists (To_String (Archive)) loop
                  Number := Number + 1;
                  Archive :=
                    To_Unbounded_String
                      (Path
                       & ".stale."
                       & Ada.Strings.Fixed.Trim
                           (Number'Image, Ada.Strings.Both));
               end loop;
               Rename (Path, To_String (Archive));
               Test.Common.Report_Err
                 ("(c) "
                  & Path
                  & ": unit no longer exists; renamed to "
                  & Simple_Name (To_String (Archive))
                  & ", which is not built, to keep its test cases.");
            end;
         else
            Test.Common.Report_Err
              ("(c) "
               & Path
               & ": no corresponding unit; leaving hand-written file in"
               & " place.");
         end if;
      end loop;
   end Remove_Stale_Tests;

end Test.Skeleton.C;
