defmodule Aesir.ZoneServer.Mmo.Mechanics.Defense.PreRenewal do
  @moduledoc """
  Pre-renewal physical and magic defense mitigation.
  """

  @behaviour Aesir.ZoneServer.Mmo.Mechanics.Defense

  alias Aesir.ZoneServer.Mmo.Mechanics.Defense

  @impl true
  def vit_def(def2, :player, _eska?, roll) do
    base = div(3 * def2, 10)
    upper = max(0, div(def2 * def2, 150) - base - 1)
    base + if(upper > 0, do: roll.(upper + 1) - 1, else: 0) + div(def2, 2)
  end

  def vit_def(def2, _unit_type, eska?, roll) do
    band = if eska?, do: 90, else: Integer.pow(div(def2, 20), 2)
    def2 + if band > 0, do: roll.(band) - 1, else: 0
  end

  @impl true
  @spec apply_def(number(), Defense.physical_context()) :: integer()
  def apply_def(damage, %{
        hard_def: hard_def,
        soft_def: soft_def,
        ignore_soft_def?: ignore_soft_def?
      }) do
    effective_hard_def = min(hard_def, 100)

    effective_soft_def = if ignore_soft_def?, do: 0, else: soft_def

    div(trunc(damage) * (100 - effective_hard_def), 100) - effective_soft_def
  end

  @impl true
  def pierce(damage, _defense, _ratio, :ignored), do: trunc(damage)

  def pierce(damage, %{hard_def: hard, soft_def: vit}, _ratio, source) do
    strength = if source == :innate, do: 2, else: 1
    div(trunc(damage) * strength * (min(hard, 100) + vit), 100)
  end

  @impl true
  @spec apply_mdef(number(), Defense.magic_context()) :: integer()
  def apply_mdef(damage, %{hard_mdef: hard_mdef, soft_mdef: soft_mdef}) do
    div(trunc(damage) * (100 - hard_mdef), 100) - soft_mdef
  end
end
