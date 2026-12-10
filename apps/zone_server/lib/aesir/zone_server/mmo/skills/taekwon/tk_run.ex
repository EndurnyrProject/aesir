defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkRun do
  @moduledoc """
  Running (TK_RUN). A self toggle: cast while not running, it starts Running
  (`sc_run`) toward the caster's facing; cast while running, it ends Running at
  once, with no cast time and no SP. Starting needs a caster that can move. Its
  levels also add 10 ATK per level to an unarmed hand's masteries
  (`Running`).

  Renewal: 3, 2.5, 2, 1.5, 0.1 and 0.5 s of variable cast plus 3, 2.5, 2, 1.5,
  1 and 0.5 s of fixed cast at levels 1 to 6, none from level 7, and a 0.3 s
  act delay. Pre-renewal: 6, 5, 4, 3, 2 and 1 s of cast at levels 1 to 6, none
  from level 7, and no act delay. Both cost 110 minus 10 per level SP.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 411,
    name: :tk_run,
    display_name: "Running",
    max_level: 10,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :misc,
    shows_own_effect: true,
    keeps_walk: true,
    toggleable: true,
    status: :sc_run,
    knockback: 4,
    sp_cost: [100, 90, 80, 70, 60, 50, 40, 30, 20, 10],
    cast_time: [
      renewal: [3_000, 2_500, 2_000, 1_500, 100, 500, 0, 0, 0, 0],
      pre_renewal: [6_000, 5_000, 4_000, 3_000, 2_000, 1_000, 0, 0, 0, 0]
    ],
    fixed_cast_time: [
      renewal: [3_000, 2_500, 2_000, 1_500, 1_000, 500, 0, 0, 0, 0],
      pre_renewal: []
    ],
    after_cast_delay: [renewal: List.duplicate(300, 10), pre_renewal: []],
    duration2: List.duplicate(150_000, 10)

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Passive
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active
  @behaviour Passive

  @doc "The cast begins only when the caster can move."
  @impl Active
  def begin_attempt(%PlayerState{} = caster, _target, _level, _definition) do
    if MovementHandler.can_move?(caster), do: {:ok, caster}, else: {:error, :skill_failed}
  end

  @doc "Ending Running has no cast at all."
  @impl Active
  def dynamic_cast_time(caster, _target, level, definition) do
    if Running.active?(caster) do
      %{cast_time: -1, fixed_cast_time: 0}
    else
      %{
        cast_time: Definition.table_at_level(definition.cast_time, level),
        fixed_cast_time: Definition.table_at_level(definition.fixed_cast_time, level)
      }
    end
  end

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()}
  def cast(%PlayerState{character_id: id} = caster, _target, level, definition) do
    result =
      if Running.active?(caster) do
        StatusInterpreter.remove_status(:player, id, :sc_run, owner_refresh: :notify)
      else
        StatusInterpreter.apply_status(:player, id, :sc_run,
          val1: level,
          val2: caster.dir,
          val4: 0,
          caster_id: id,
          source_type: :player
        )
      end

    show(caster, definition.id, level, if(result == :ok, do: 1, else: 0))
    {:ok, caster}
  end

  defp show(
         %PlayerState{character_id: id, map_name: map_name, x: x, y: y},
         skill_id,
         level,
         result
       ) do
    Broadcast.to_in_range(map_name, x, y, Config.view_range(), %SkillEffect{
      src_id: id,
      target_id: id,
      skill_id: skill_id,
      level: level,
      result: result
    })
  end

  @impl Passive
  def atk_bonus(level, %{weapon_type: :fist}), do: 10 * level
  def atk_bonus(_level, _ctx), do: 0
end
