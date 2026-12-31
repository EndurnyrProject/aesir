defmodule Aesir.ZoneServer.Mmo.StatusEffect.Manner do
  @moduledoc "Signed character manner and the restrictions captured when a mute starts."

  @bits %{chat: 1, skill: 2, command: 4, item: 8, room: 16}

  @doc "Checks the stored mask, independent of subsequent configuration changes."
  @spec blocks?(integer(), :chat | :skill | :command | :item | :room) :: boolean()
  def blocks?(mask, action), do: Bitwise.band(mask, Map.fetch!(@bits, action)) != 0

  @doc "Subtracts a penalty without granting positive credit or wrapping the signed field."
  @spec adjust(integer(), integer()) :: {:ok, integer()} | {:error, :out_of_range}
  def adjust(current, amount) do
    result = min(current - amount, 0)
    if result < -32_768, do: {:error, :out_of_range}, else: {:ok, result}
  end
end
