package Null_Arrays is
   type Empty_Array is array (1 .. -1) of Integer;
   type Adjacent_Bounds is array (1 .. 0) of Integer;

   function Total_Length (X : Adjacent_Bounds; Y : Empty_Array) return Natural
   is (X'Length + Y'Length);
end Null_Arrays;
