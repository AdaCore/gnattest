package body Tagged_Cases is

  procedure P0 (V: Concrete_Root) is
  begin
    null;
  end P0;

  procedure P1 (V: Abstract_Child) is
  begin
    null;
  end P1;

  procedure P2 (V: Concrete_Grandchild) is
  begin
    null;
  end P2;
end Tagged_Cases;
