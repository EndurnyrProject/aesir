defmodule Aesir.ZoneServer.Unit.Zeny do
  @moduledoc """
  Zeny balance policy.
  """

  alias Aesir.Commons.Metrics

  @doc "Counts non-transfer changes to circulation at the settled balance."
  @spec record(:npc_shop | :script | :admin | :refine | :death | :vending_tax | :skill, integer()) ::
          :ok
  def record(_reason, 0), do: :ok

  def record(reason, delta) do
    direction = if delta > 0, do: "source", else: "sink"
    attrs = %{reason: Atom.to_string(reason), direction: direction}
    Metrics.record(:"aesir.zeny.operations", 1, attrs)
    Metrics.record(:"aesir.zeny.amount", abs(delta), attrs)
  end

  @doc """
  Returns the maximum zeny balance.
  """
  @spec max_zeny() :: pos_integer()
  def max_zeny, do: 2_147_483_647
end
