with Tagge_Cases; use Tagged_Cases;

package Concr_Grandchild is
   type Concrete_Grandchild is new Abstract_Child with record
      Z : Integer;
   end record;

   procedure P2 (V : Concrete_Grandchild);
end Concr_Grandchild;
