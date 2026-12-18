pragma Ada_2012;
with Interfaces.C;

package Pack is
   package Bar is

      procedure Increment (X : access Interfaces.C.unsigned)
      with
        Import,
        Convention    => C,
        External_Name => "ignored",
        Link_Name     => "increment";

      function "or"
        (L, R : Interfaces.C.unsigned) return Interfaces.C.unsigned;
      function "or" (L, R : Interfaces.C.int) return Interfaces.C.int;
      procedure Reset;
      procedure Read (Value : out Interfaces.C.int);

   private
      pragma Interface (C, "or");
      pragma Import_Function
        (Internal        => "or",
         External        => "or_unsigned",
         Parameter_Types => (Interfaces.C.unsigned, Interfaces.C.unsigned),
         Result_Type     => Interfaces.C.unsigned);
      pragma Import_Function
        ("or", "or_int",
         (Interfaces.C.int, Interfaces.C.int), Interfaces.C.int);

      pragma Import (C, Reset);
      pragma Import_Procedure (Reset, "reset_state");
      pragma Import (C, Read);
      pragma Import_Valued_Procedure
        (Internal => Read, External => "read_value");
   end Bar;
end Pack;
