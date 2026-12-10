with Ada.Text_IO; use Ada.Text_IO;
with Interfaces;  use Interfaces;

with TGen.Random; use TGen.Random;

procedure TGen_Random is
   generic
      type Unsigned is mod <>;
      with function Draw (Width : Positive) return Unsigned;
   procedure Check_Draw_Bits;

   procedure Check_Draw_Bits is
   begin
      Reset (1234);
      for Width in 1 .. Unsigned'Size loop
         declare
            High_Bit  : constant Unsigned := 2 ** (Width - 1);
            Seen_Low  : Boolean := False;
            Seen_High : Boolean := False;
         begin
            for Sample in 1 .. 128 loop
               declare
                  Value : constant Unsigned := Draw (Width);
               begin
                  if Width < Unsigned'Size and then Value >= 2 * High_Bit
                  then
                     raise Program_Error
                       with "Draw_Bits returned more than"
                            & Width'Image & " bits (type size"
                            & Unsigned'Size'Image & ")";
                  end if;

                  Seen_Low := Seen_Low or else Value < High_Bit;
                  Seen_High := Seen_High or else Value >= High_Bit;
               end;
            end loop;

            if not (Seen_Low and Seen_High) then
               raise Program_Error
                 with "Draw_Bits did not vary its highest bit at width"
                      & Width'Image & " (type size"
                      & Unsigned'Size'Image & ")";
            end if;
         end;
      end loop;
   end Check_Draw_Bits;

   procedure Check_64 is new Check_Draw_Bits (Unsigned_64, Draw_Bits);
   procedure Check_128 is new Check_Draw_Bits (Unsigned_128, Draw_Bits);

   procedure Check_Coin (Probability : Float);

   procedure Check_Coin (Probability : Float) is
      Samples : constant := 10_000;
      Hits    : Natural := 0;
   begin
      Reset (1234);
      for Sample in 1 .. Samples loop
         if Biased_Coin (Probability) then
            Hits := Hits + 1;
         end if;
      end loop;

      declare
         Observed : constant Float := Float (Hits) / Float (Samples);
      begin
         if abs (Observed - Probability) > 0.025 then
            raise Program_Error
              with "Biased_Coin expected probability" & Probability'Image
                   & ", observed" & Observed'Image;
         end if;
      end;
   end Check_Coin;

begin
   Check_64;
   Check_128;

   if Biased_Coin (0.0) or else not Biased_Coin (1.0) then
      raise Program_Error with "Biased_Coin failed at 0.0 or 1.0";
   end if;

   Check_Coin (0.25);
   Check_Coin (0.5);
   Check_Coin (0.75);
   Check_Coin (0.3125);

   Put_Line ("TGen.Random checks passed");
end TGen_Random;
