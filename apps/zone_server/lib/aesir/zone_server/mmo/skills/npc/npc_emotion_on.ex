defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcEmotionOn do
  @moduledoc """
  Emotion On adds the selected mode to the monster's current behavior. A
  passive selection removes aggression but keeps the current target.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 474,
    name: :npc_emotion_on,
    display_name: "Emotion ON",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    hit: :normal,
    effect_source: :none,
    status: :sc_modechange

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcEmotion

  @behaviour Active

  @impl Active
  def cast(_caster, _target, _level, _definition), do: {:error, :mob_only}

  @impl Active
  defdelegate mob_cast(caster, target, level, definition, row), to: NpcEmotion
end
