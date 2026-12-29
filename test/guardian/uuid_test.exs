defmodule Guardian.UUIDTest do
  use ExUnit.Case, async: true

  test "generates version 4 UUIDs" do
    for _ <- 1..100 do
      assert Guardian.UUID.generate() =~
               ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/
    end
  end

  test "generates a different value each time" do
    uuids = for _ <- 1..100, do: Guardian.UUID.generate()

    assert uuids == Enum.uniq(uuids)
  end
end
