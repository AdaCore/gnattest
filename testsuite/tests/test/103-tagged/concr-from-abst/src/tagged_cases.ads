package Tagged_Cases is

   type Concrete_Root is tagged record
      X : Integer;
   end record;

   procedure P0 (V : Concrete_Root);

   type Abstract_Child is abstract new Concrete_Root with record
      Y : Integer;
   end record;

   procedure P1 (V : Abstract_Child);

   type Concrete_Grandchild is new Abstract_Child with record
      Z : Integer;
   end record;

   procedure P2 (V : Concrete_Grandchild);

end Tagged_Cases;
