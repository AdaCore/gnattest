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

with Test.Common;

package Test.Skeleton.C is

   procedure Process_Source
     (File_Path  : String;
      Tests_Dir  : String;
      Clang_Args : Test.Common.String_Lists.List);
   --  Generate (or merge into) a Unity test file for the C source unit at
   --  File_Path.
   --
   --  Walks the translation unit via libclang, parsing with the Clang_Args
   --  command-line arguments (include directories and compiler switches
   --  from the enclosing project), and emits one TEST stub per top-level
   --  function definition with external linkage whose location is in
   --  File_Path itself (declarations from transitively #included headers,
   --  and static functions, which a separate translation unit cannot call,
   --  are skipped). Output lands at <Tests_Dir>/test_<stem>.c; the
   --  directory is recorded in Test.Common.C_Out_Dirs.
   --
   --  File layout is a sequence of generated/user-editable section pairs.
   --  The file prelude and each per-function header carry a marker block:
   --
   --     // BEGIN GENERATED CODE -- DO NOT EDIT
   --     // function-hash: <16-char hex>
   --     // source: <basename>:<line>
   --     // signature: <written-signature>
   --     // END GENERATED CODE
   --     TEST(<unit>, <name>) {
   --        <user-editable body>
   --     }
   --
   --  The marker block is *above* each TEST so the user can freely change
   --  the suite/test names and the body. Merge semantics on re-run:
   --
   --    * A matching hash keeps the editable text with its function when
   --      the marker is refreshed. Trailing whitespace is trimmed at section
   --      boundaries.
   --    * A function that disappears leaves a commented-out test and a
   --      warning. The user can recover or delete the test.
   --    * Existing marker block with no TEST below it => warned as orphaned.
   --    * Function in source with no matching marker block => new section
   --      appended at the end with a default-failing stub.
   --
   --  Hash basis: SHA1 truncated to 16 hex chars over
   --      <basename>:<func-name>:<return-type>(<param-types>[, ...])
   --  with a trailing ", ..." marking variadic functions.
   --  When a macro supplies the function name, its invocation is the written
   --  signature instead of a reconstructed prototype.

   procedure Note_Source (File_Path : String);
   --  Record that the C source unit at File_Path is in the project tree,
   --  whether this run processes it or not, so that Remove_Stale_Tests keeps
   --  its test file.

   function Is_Generated (Path : String) return Boolean;
   --  True when Path contains a generated section marker

   procedure Remove_Stale_Tests;
   --  Set aside test files left behind by C units that no longer exist. A
   --  test_<stem>.c in a C_Out_Dirs directory is stale when its stem is
   --  not in Test.Common.C_Processed_Stems: no source of the project tree
   --  has it. A stale file gnattest generated (it carries a marker block) is
   --  renamed to test_<stem>.c.stale, so that the driver no longer builds it
   --  and its hand-written cases are kept. A stale file with no marker block
   --  is hand-written and left in place, with a warning that it is orphaned.
   --  Call it after all C sources are processed and noted, so the stems set
   --  is complete.

end Test.Skeleton.C;
