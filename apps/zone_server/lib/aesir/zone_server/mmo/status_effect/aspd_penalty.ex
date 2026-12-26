defmodule Aesir.ZoneServer.Mmo.StatusEffect.AspdPenalty do
  @moduledoc """
  The attack slowdown of Joint Beat, Gravitation Field and Battle Chant's
  affliction: a percentage of the attack speed rate, which on a classic
  Homunculus is 10 ms of attack delay per percent instead.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition

  @doc "The attack speed modifiers of a `percent` slowdown."
  @spec modifiers(non_neg_integer(), Definition.context()) :: %{atom() => integer()}
  def modifiers(percent, context) do
    case {GameMode.mode(), context} do
      {:pre_renewal, %{unit_type: :homunculus}} -> %{hom_attack_delay_cut: -10 * percent}
      _other -> %{aspd_rate: -percent}
    end
  end
end
