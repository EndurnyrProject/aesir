defmodule Aesir.ZoneServer.Mmo.Skills.Guild.GdEmergencyMove do
  @moduledoc """
  Emergency Move (GD_EMERGENCY_MOVE). Master-cast guild area buff: same-guild
  players within 15 cells gain +25% movement speed for 10s. 60s cooldown.
  Renewal only: the pre-renewal guild skill tree does not have it.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 10_019,
    name: :gd_emergency_move,
    hit: :normal,
    display_name: "Emergency Move",
    max_level: 1,
    shows_own_effect: true,
    target_type: :self,
    splash_radius: 15,
    cooldown: [60_000],
    damage_splash: [renewal: true, pre_renewal: false],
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

    GuildArea.buff_guildmates(caster, definition.splash_radius, :sc_emergency_move,
      val1: 1,
      duration: 10_000
    )

    {:ok, caster}
  end
end
