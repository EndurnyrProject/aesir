defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcEmotion do
  @moduledoc """
  Emotion shows the monster's selected bubble and optionally switches its AI
  mode. Setting a mode drops a combat target. Selecting the original mode
  clears the override instead. Emotion On adds modes without dropping targets.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 197,
    name: :npc_emotion,
    display_name: "Emotion",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    hit: :normal,
    effect_source: :none,
    status: :sc_modechange

  import Bitwise

  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.ModeChange
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit.Emote
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Mob.Handlers.StatsHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState

  @behaviour Active

  @impl Active
  def cast(_caster, _target, _level, _definition), do: {:error, :mob_only}

  @impl Active
  def mob_cast(%MobState{} = caster, {:unit, type, id}, level, definition, row) do
    fields = row.condition
    Emote.show({type, id}, band(fields[:val1] || 0, 0xFF))
    {set, add, remove, reset} = masks(definition.name, caster, fields)

    if reset, do: Interpreter.remove_status(type, id, :sc_modechange)

    caster =
      if set != 0 and caster.skill_state not in [:idle, :walk],
        do: AIStateMachine.unlock_target(caster, System.system_time(:millisecond)),
        else: caster

    change = set != 0 or add != 0
    if change, do: ModeChange.change(caster, level, set, add, remove)

    changed =
      if reset or change,
        do: StatsHandler.replace_base(caster, caster.base, ["Mode"]),
        else: caster

    {:ok, %{changed | aggressive: MobState.mode?(changed, :angry)}}
  end

  defp masks(skill, caster, fields) do
    [set, add, remove, clear] = Enum.map([:val2, :val3, :val4, :val5], &(fields[&1] || 0))
    reset = clear != 0

    cond do
      skill == :npc_emotion_on and set != 0 ->
        aggressive = MobMode.mask([:aggressive])
        remove = if band(set, aggressive) == 0, do: bor(remove, aggressive), else: remove
        {0, bor(add, set), remove, reset}

      skill == :npc_emotion and set == MobMode.mask(caster.mob_data.modes) ->
        {0, add, remove, true}

      true ->
        {set, add, remove, reset}
    end
  end
end
