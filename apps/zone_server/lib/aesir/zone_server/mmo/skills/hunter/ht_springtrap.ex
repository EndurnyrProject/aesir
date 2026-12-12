defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtSpringtrap do
  @moduledoc """
  Spring Trap (HT_SPRINGTRAP). Springs a trap from a distance.

  Renewal and pre-renewal agree: springs a trap 4 to 8 cells away for 10 SP.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 131,
    name: :ht_springtrap,
    shows_own_effect: true,
    effect_source: :caster,
    display_name: "Spring Trap",
    max_level: 5,
    target_type: :ground,
    skill_unit_target: true,
    damage_type: :no_damage,
    range: [4, 5, 6, 7, 8],
    sp_cost: [10, 10, 10, 10, 10],
    damage_kind: :misc

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Traps
  alias Aesir.ZoneServer.Unit.Player.Handlers.FalconHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @doc "A player's cast begins only with a falcon."
  @impl Active
  @spec begin_attempt(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, :falcon_required}
  def begin_attempt(%PlayerState{} = caster, _target, _level, _definition) do
    if FalconHandler.falcon?(caster), do: {:ok, caster}, else: {:error, :falcon_required}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @doc "It is aimed at a unit, a trap by its cell id, or at a cell for clients that send one."
  @impl Active
  @spec validate(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, atom()}
  def validate(_caster, :self, _level, _definition), do: :ok
  def validate(_caster, {:unit, _unit}, _level, _definition), do: :ok
  def validate(_caster, {:ground, _x, _y}, _level, _definition), do: :ok
  def validate(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(caster, :self, level, definition) do
    Effect.show(caster, :self, level, definition)
    {:ok, caster}
  end

  def cast(caster, {:unit, unit}, level, definition) do
    # The effect shows on the aimed unit whatever it is; only an armed trap or
    # an Ankle Snare that failed its catch springs: a snare holding a target, a
    # used trap and any other unit are no-ops that still complete the cast.
    case Traps.aim_unit(unit, :spring) do
      {:error, :not_found} -> Effect.show(caster, {:unit, unit}, level, definition)
      aimed -> act(caster, aimed, level, definition)
    end

    {:ok, caster}
  end

  def cast(caster, {:ground, x, y}, level, definition) do
    case Traps.aim(caster.map_name, x, y, :spring) do
      {:error, :not_found} -> :ok
      aimed -> act(caster, aimed, level, definition)
    end

    {:ok, caster}
  end

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  defp act(caster, {:ok, trap}, level, definition) do
    show(caster, trap, level, definition)
    _ = Manager.spring_trap_group(trap.group_id)
  end

  defp act(caster, {:error, _reason, unit}, level, definition),
    do: show(caster, unit, level, definition)

  defp show(_caster, %{cell_id: nil}, _level, _definition), do: :ok

  defp show(caster, %{cell_id: cell_id}, level, definition),
    do: Effect.show(caster, {:unit, {:skill_unit, cell_id}}, level, definition)
end
