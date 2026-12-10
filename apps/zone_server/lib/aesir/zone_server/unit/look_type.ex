defmodule Aesir.ZoneServer.Unit.LookType do
  @moduledoc """
  Constants for client look-type ids used in appearance sprite change packets.

  Values mirror the Ragnarok Online `LOOK_*` enumeration so the Rust client
  has a familiar mapping.
  """

  @look_types [
    base: 0,
    hair: 1,
    weapon: 2,
    head_bottom: 3,
    head_top: 4,
    head_mid: 5,
    clothes_color: 7,
    shield: 8,
    shoes: 9,
    robe: 12,
    body2: 13
  ]

  for {name, value} <- @look_types do
    @doc "The `#{name}` look type id, #{value}."
    @spec unquote(name)() :: unquote(value)
    def unquote(name)(), do: unquote(value)
  end

  @doc "The highest clothes palette the client draws (the shipped client configuration)."
  @spec max_clothes_color() :: 7
  def max_clothes_color, do: 7

  @doc "Caps a saved clothes colour to the palettes the client draws, 0 to `max_clothes_color/0`."
  @spec cap_clothes_color(integer()) :: non_neg_integer()
  def cap_clothes_color(color), do: cap(color, max_clothes_color())

  @doc "Caps a hair style to the styles the client draws, 0 to 42 (the shipped client configuration)."
  @spec cap_hair(integer()) :: non_neg_integer()
  def cap_hair(style), do: cap(style, 42)

  @doc "Caps a hair colour to the colours the client draws, 0 to 8 (the shipped client configuration)."
  @spec cap_hair_color(integer()) :: non_neg_integer()
  def cap_hair_color(color), do: cap(color, 8)

  defp cap(value, highest) when is_integer(value), do: value |> max(0) |> min(highest)
end
