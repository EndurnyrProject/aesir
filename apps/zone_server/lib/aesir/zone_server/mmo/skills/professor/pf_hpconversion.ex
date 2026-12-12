defmodule Aesir.ZoneServer.Mmo.Skills.Professor.PfHpconversion do
  @moduledoc """
  Indulge (PF_HPCONVERSION). After its SP is spent, pays a tenth of max HP to
  regain that amount of SP per level, clamped at max SP. Refused when SP is
  already full; with HP not above the charge the SP is spent and nothing else
  happens.

  Both modes: 1 to 5 SP, instant. Renewal: 0.5 s after-cast delay. Pre-renewal:
  1 to 1.8 s after-cast delay.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    id: 373,
    name: :pf_hpconversion,
    display_name: "Indulge",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    sp_cost: [1, 2, 3, 4, 5],
    after_cast_delay: [
      renewal: List.duplicate(500, 5),
      pre_renewal: [1_000, 1_200, 1_400, 1_600, 1_800]
    ]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @doc "A player whose SP is full cannot begin the cast; the refusal is silent."
  @impl Active
  @spec begin_attempt(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, :caster_restricted}
  def begin_attempt(
        %PlayerState{stats: %{current_state: %{sp: sp}, derived_stats: %{max_sp: sp}}},
        _target,
        _level,
        _definition
      ),
      do: {:error, :caster_restricted}

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:failed, PlayerState.t(), :failed}
  def cast(%PlayerState{} = caster, :self, level, definition) do
    current = caster.stats.current_state
    charge = div(caster.stats.derived_stats.max_hp, 10)

    if current.hp > charge do
      Effect.show(caster, :self, level, definition)
      {:ok, convert(caster, charge, level)}
    else
      {:failed, caster, :failed}
    end
  end

  defp convert(%PlayerState{stats: stats} = caster, charge, level) do
    current = stats.current_state
    sp = min(current.sp + charge * level, stats.derived_stats.max_sp)
    current = %{current | hp: current.hp - charge, sp: sp}
    %{caster | stats: %{stats | current_state: current}}
  end
end
