package Pkg is
   type Pair is array (Boolean) of Integer;
   Values : constant Pair := [1, 2];

   function Lookup (Key : Boolean) return Integer is (Values (Key));
end Pkg;
