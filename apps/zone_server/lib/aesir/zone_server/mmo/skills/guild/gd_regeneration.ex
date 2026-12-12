defmodule Aesir.ZoneServer.Mmo.Skills.Guild.GdRegeneration do
  @moduledoc """
  Regeneration (GD_REGENERATION). Master-cast guild area buff: same-guild
  players within 15 cells regenerate faster for 60s - HP rate +200/+200/+300
  percent and SP rate +100/+200/+300 percent by level. Renewal: 180s
  cooldown. Pre-renewal: 1 SP, and the cast blocks the guild skills for 300s
  (`GuildCooldown`).
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 10_011,
    name: :gd_regeneration,
    hit: :normal,
    display_name: "Regeneration",
    max_level: 3,
    shows_own_effect: true,
    duration2: [renewal: [], pre_renewal: List.duplicate(300_000, 3)],
    ignore_dex: true,
    ignore_status_cast: true,
    target_type: :self,
    splash_radius: 15,
    sp_cost: [renewal: [], pre_renewal: [1, 1, 1]],
    cooldown: [renewal: List.duplicate(180_000, 3), pre_renewal: []],
    damage_splash: true,
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GuildArea

  @behaviour Active

  @impl Active
  def begin_attempt(caster, _target, _level, _definition) do
    with :ok <- GuildArea.validate_master(caster), do: {:ok, caster}
  end

  @impl Active
  def rearm_cooldowns(caster, level, definition, now),
    do: GuildArea.rearm_cooldowns(caster, level, definition, now)

  @impl Active
  def cast(caster, :self, level, definition) do
    GuildArea.show_effect(caster, level, definition)

    GuildArea.buff_guildmates(caster, definition.splash_radius, :sc_regeneration,
      val1: level,
      duration: 60_000
    )

    {:ok, caster}
  end
end
