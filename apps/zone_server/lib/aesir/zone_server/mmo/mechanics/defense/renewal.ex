defmodule Aesir.ZoneServer.Mmo.Mechanics.Defense.Renewal do
  @moduledoc """
  Renewal physical and magic defense mitigation. Physical DEF truncates its
  quotient before soft DEF is subtracted, so a result below zero is exact.
  """

  @behaviour Aesir.ZoneServer.Mmo.Mechanics.Defense

  alias Aesir.ZoneServer.Mmo.Mechanics.Defense

  @impl true
  def vit_def(def2, _unit_type, _eska?, _roll), do: def2

  @impl true
  @spec apply_def(number(), Defense.physical_context()) :: number()
  def apply_def(damage, %{hard_def: hard_def, soft_def: soft_def}) do
    effective_hard_def = effective_def(hard_def)

    trunc(damage * (4000 + effective_hard_def) / (4000 + 10 * effective_hard_def)) - soft_def
  end

  @impl true
  def pierce(damage, %{hard_def: hard}, ratio, _source) do
    trunc(damage) + div(effective_def(hard) * ratio, 200)
  end

  defp effective_def(-400), do: -399
  defp effective_def(hard), do: hard

  @impl true
  @spec apply_mdef(number(), Defense.magic_context()) :: number()
  def apply_mdef(damage, %{hard_mdef: hard_mdef, soft_mdef: soft_mdef}) do
    effective_hard_mdef = max(hard_mdef, 0)

    damage * (1000 + effective_hard_mdef) / (1000 + 10 * effective_hard_mdef) - soft_mdef
  end
end
