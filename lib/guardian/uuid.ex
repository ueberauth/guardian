defmodule Guardian.UUID do
  @moduledoc false

  @doc "Generates a random (version 4) UUID string."
  @spec generate() :: String.t()
  def generate do
    <<a::48, _::4, b::12, _::2, c::62>> = :crypto.strong_rand_bytes(16)
    hex = Base.encode16(<<a::48, 4::4, b::12, 2::2, c::62>>, case: :lower)
    <<g1::binary-8, g2::binary-4, g3::binary-4, g4::binary-4, g5::binary-12>> = hex

    Enum.join([g1, g2, g3, g4, g5], "-")
  end
end
