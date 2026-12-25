defmodule Aesir.ZoneServer.Mmo.Skills.Clown.CgHermode do
  @moduledoc """
  Wand of Hermode grants complete magic immunity and blocks support casts.
  It requires an instrument or whip and lasts ten to thirty seconds by level.

  Renewal snapshots living party members, guildmates and allied guild members
  within three cells, including the caster. It costs twenty to sixty SP.
  Allies lose the Hermode removal-set buffs; the caster keeps theirs.

  Pre-renewal requires a warp or NPC touch area within one cell, costs twenty
  to sixty SP and maintains a seven-by-seven field that grants immunity to
  every unit standing in it, players and monsters alike, lost immediately on
  exit; the caster gets it only under the Bard and Dancer link. Every placement
  strips the Hermode removal-set buffs from party and guild allies, never from
  the caster. The caster is always rooted and pays one SP every five seconds.
  No partner is required.

  A caster whose account group bans it from acting on players reaches no ally
  in either mode: renewal grants it to nobody, the caster included, and the
  classic field strips no ally's buffs.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 488,
    name: :cg_hermode,
    effect_source: [renewal: :caster, pre_renewal: :none],
    display_name: "Wand of Hermode",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    splash_radius: [renewal: 3, pre_renewal: 1],
    duration: [10_000, 15_000, 20_000, 25_000, 30_000],
    duration2: [10_000, 15_000, 20_000, 25_000, 30_000],
    sp_cost: [20, 30, 40, 50, 60],
    require_weapon: [:musical, :whip],
    status: :sc_hermode,
    damage_kind: :misc

  use Aesir.ZoneServer.Mmo.Skill.Performance

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Performance
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Field
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @doc """
  Pre-renewal starts the cast only beside a warp portal, one whose area comes
  within a cell of the caster; other NPCs and a disabled warp do not count.
  The refusal is the generic failure. Renewal has no such condition.
  """
  @impl Active
  @spec begin_attempt(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, :no_npc_nearby}
  def begin_attempt(caster, _target, _level, _definition) do
    if GameMode.mode() == :pre_renewal and
         not warp_within?(caster.map_name, caster.x, caster.y, 1),
       do: {:error, :no_npc_nearby},
       else: {:ok, caster}
  end

  defp warp_within?(map_name, x, y, range) do
    case Warps.for_map(map_name) do
      {:ok, warps} ->
        Enum.any?(warps, fn %Warp{x: wx, y: wy, xs: xs, ys: ys} = warp ->
          abs(wx - x) <= xs + range and abs(wy - y) <= ys + range and NpcSession.enabled?(warp)
        end)

      :error ->
        false
    end
  end

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, term()}
  def cast(caster, :self, level, definition) do
    Performance.perform(caster, definition, level, :sc_hermode, [val1: level],
      scope: :players,
      radius: 3,
      eligible?: &party_or_guild?(caster, &1),
      kind: :ensemble,
      ignore_land_protector: true,
      layout_radius: 3,
      linger_ms: 0,
      reach: :all,
      upkeep: 5,
      root: :always
    )
  end

  @impl Ground
  @spec field_support(Group.t()) :: map()
  def field_support(%Group{} = group) do
    group
    |> Field.field_support()
    |> Map.put(:on_place, &strip_ally_buffs(group, &1))
  end

  defp strip_ally_buffs(%Group{caster_type: type, caster_id: id} = group, mover) do
    if mover != {type, id} and not CombatPermissions.blocked?({type, id}, mover) and
         Field.reaches?(:party_or_guild, group, mover),
       do: ClearBuffs.clear(mover, [:hermode])

    :ok
  end

  defp party_or_guild?(caster, target) do
    not CombatPermissions.blocked?(
      {:player, caster.character_id},
      {:player, target.character_id}
    ) and
      (caster.character_id == target.character_id or
         (is_integer(caster.party_id) and caster.party_id > 0 and
            caster.party_id == target.party_id) or
         Relations.friendly?(caster.guild_id, target.guild_id))
  end
end
