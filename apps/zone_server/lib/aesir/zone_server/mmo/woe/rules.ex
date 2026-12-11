defmodule Aesir.ZoneServer.Mmo.Woe.Rules do
  @moduledoc """
  Finite siege-ground rules shared by WoE consumers.

  A guild-owned mob (a hired guardian) is hostile to every guild but its own
  and its allies: it is only targetable, and only attacks, during an active
  siege, and neither side may hit the other when they are friendly (same or
  allied guild).
  """

  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @emperium_mob_id 1288
  @guild_approval_skill_id 10_000
  @clone_ids 3_999..20_020

  @doc """
  Returns whether a map is War of Emperium ground or a battleground: any GvG
  map or castle, TE included, whether or not a siege runs.
  """
  @spec ground?(String.t()) :: boolean()
  def ground?(map_name) do
    Enum.any?(
      [:gvg, :gvg_te, :gvg_castle, :gvg_te_castle, :battleground],
      &MapFlags.get(map_name, &1)
    )
  end

  @doc "Returns whether siege is currently active on a map (`MapFlags.gvg?/1`)."
  @spec active?(String.t()) :: boolean()
  def active?(map_name), do: MapFlags.gvg?(map_name)

  @typedoc "Hit metadata; a hit without a skill id uses the normal-attack rate."
  @type hit_info :: %{optional(:skill_id) => non_neg_integer() | nil, optional(atom()) => term()}

  @typedoc "Why siege rules disallow a hit on an Emperium or guild-owned unit."
  @type rejection ::
          :siege_inactive
          | :guild_required
          | :approval_required
          | :owner_guild
          | :skill_not_allowed

  @doc """
  Validates a siege hit. On active siege ground, a standalone Emperium needs
  guild membership but not Guild Approval; elsewhere it is an enemy of every
  attacker. A castle Emperium is hit only by an eligible guild with Approval
  (a monster other than a player clone needs no Approval),
  and only on active siege ground: outside the siege no castle Emperium is a
  target, not even an unowned castle's (a project ruling: unowned castles are
  not conquerable between sieges).

  An unresolved attacker at damage settlement is represented by an empty map.
  """
  @spec validate_target(Combatant.t() | %{}, Combatant.t(), hit_info()) ::
          :ok | {:error, rejection()}
  def validate_target(
        attacker,
        %{unit_type: :mob, monster_id: @emperium_mob_id} = target,
        hit_info
      )
      when is_map(attacker) and is_map(hit_info) do
    with {:ok, castle_state, guild_id} <- emperium_relation(attacker, target),
         :ok <- ensure_castle_approval(castle_state, attacker, guild_id),
         :ok <- ensure_not_castle_owner(castle_state, guild_id) do
      ensure_attack_allowed(hit_info)
    end
  end

  def validate_target(attacker, target, hit_info)
      when is_map(attacker) and is_map(target) and is_map(hit_info),
      do: validate_guild_relation(attacker, target)

  @doc """
  Validates a siege target counted by a skill that splits its damage among the
  enemies around its target. It runs only the relation checks of
  `validate_target/3`: it skips the attacking guild's Guild Approval and the
  Emperium's skill restriction, which gate only a hit.
  """
  @spec validate_counted_target(Combatant.t(), Combatant.t()) :: :ok | {:error, rejection()}
  def validate_counted_target(attacker, %{unit_type: :mob, monster_id: @emperium_mob_id} = target) do
    with {:ok, castle_state, guild_id} <- emperium_relation(attacker, target),
         do: ensure_not_castle_owner(castle_state, guild_id)
  end

  def validate_counted_target(attacker, target), do: validate_guild_relation(attacker, target)

  @doc """
  Returns the siege-ground damage percentage for hit metadata: 100 for a skill
  that ignores the siege reduction, 60 for any other skill, 80 for a normal
  attack.
  """
  @spec damage_rate(hit_info()) :: 60 | 80 | 100
  def damage_rate(%{skill_id: skill_id}) when is_integer(skill_id) do
    case Catalog.by_id(skill_id) do
      {:ok, %{ignore_gvg_reduction: true}} -> 100
      _other -> 60
    end
  end

  def damage_rate(_hit_info), do: 80

  @doc """
  Applies a siege `rate` to positive `damage`, once per damage type the hit
  carries (a misc hit that also counts as a weapon hit is cut twice, each cut
  rounded down), with a floor of 1. Zero or negative damage is unchanged.
  """
  @spec apply_rate(integer(), 60 | 80 | 100, hit_info()) :: integer()
  def apply_rate(damage, rate, hit_info) when damage > 0 do
    1..cuts(hit_info)
    |> Enum.reduce(damage, fn _cut, acc -> div(acc * rate, 100) end)
    |> max(1)
  end

  def apply_rate(damage, _rate, _hit_info), do: damage

  defp cuts(%{dmg_type: :misc} = hit_info),
    do: if(DamageShared.weapon_hit?(hit_info), do: 2, else: 1)

  defp cuts(_hit_info), do: 1

  @doc "Returns whether a usable item has a modeled siege-ground use restriction."
  @spec item_allowed?(pos_integer(), String.t()) :: boolean()
  def item_allowed?(_item_id, _map_name), do: true

  @doc "Returns whether a status may be applied on the map under siege-ground rules."
  @spec status_allowed?(atom(), String.t()) :: boolean()
  def status_allowed?(status, map_name) do
    not ground?(map_name) or status != :sc_endure
  end

  defp ensure_active(map_name) do
    if active?(map_name), do: :ok, else: {:error, :siege_inactive}
  end

  defp validate_guild_relation(attacker, %{unit_type: :mob, guild_id: guild_id} = target)
       when is_integer(guild_id) and guild_id > 0 do
    with :ok <- ensure_active(target.map_name) do
      ensure_not_friendly(guild_id, guild_id_of(attacker))
    end
  end

  defp validate_guild_relation(%{unit_type: :mob, guild_id: guild_id} = attacker, target)
       when is_integer(guild_id) and guild_id > 0 do
    with :ok <- ensure_active(attacker.map_name),
         do: ensure_not_friendly(guild_id, guild_id_of(target))
  end

  defp validate_guild_relation(_attacker, _target), do: :ok

  # A castle Emperium returns its castle state; any Emperium on a castle map
  # counts, whichever spawned it. Off active GvG ground no castle Emperium is a
  # target, owned or not. A standalone one has no castle state: on active GvG
  # ground it needs a guild, elsewhere it is anyone's enemy.
  defp emperium_relation(attacker, target) do
    case CastleDb.by_map(target.map_name) do
      :error ->
        standalone_relation(active?(target.map_name), attacker)

      {:ok, castle} ->
        with :ok <- ensure_active(target.map_name), do: castle_relation(castle, attacker)
    end
  end

  defp standalone_relation(true, attacker) do
    with {:ok, guild_id} <- attacking_guild(attacker), do: {:ok, nil, guild_id}
  end

  defp standalone_relation(false, attacker), do: {:ok, nil, guild_id_of(attacker)}

  defp castle_relation(castle, attacker) do
    with {:ok, guild_id} <- attacking_guild(attacker),
         do: {:ok, CastleStore.get(castle.id), guild_id}
  end

  # A player's monster whose owner is not on the server attacks as a monster of
  # its own, guildless and without needing a guild.
  defp attacking_guild(%Combatant{unit_type: :mob, social_root: {:player, owner_id}}) do
    case UnitRegistry.get_unit(:player, owner_id) do
      {:ok, {_module, owner_state, _pid}} -> member_guild(Map.get(owner_state, :guild_id))
      {:error, :not_found} -> {:ok, 0}
    end
  end

  defp attacking_guild(attacker), do: member_guild(guild_id_of(attacker))

  defp member_guild(guild_id) do
    with :ok <- ensure_guild(guild_id), do: {:ok, guild_id}
  end

  defp ensure_castle_approval(nil, _attacker, _guild_id), do: :ok

  defp ensure_castle_approval(_castle_state, %{unit_type: :mob, monster_id: id}, _guild_id)
       when id not in @clone_ids,
       do: :ok

  defp ensure_castle_approval(_castle_state, _attacker, guild_id) do
    with {:ok, guild} <- fetch_guild(guild_id) do
      if GuildState.skill_level(guild, @guild_approval_skill_id) > 0,
        do: :ok,
        else: {:error, :approval_required}
    end
  end

  defp ensure_not_castle_owner(nil, _guild_id), do: :ok

  defp ensure_not_castle_owner(castle_state, guild_id),
    do: ensure_not_friendly(castle_state.owner_guild_id, guild_id)

  defp guild_id_of(%Combatant{unit_type: type, social_root: {:player, owner_id}})
       when type in [:homunculus, :mob] do
    case UnitRegistry.get_unit(:player, owner_id) do
      {:ok, {_module, owner_state, _pid}} -> Map.get(owner_state, :guild_id)
      {:error, :not_found} -> nil
    end
  end

  defp guild_id_of(combatant), do: Map.get(combatant, :guild_id)

  defp ensure_guild(guild_id) when is_integer(guild_id) and guild_id > 0, do: :ok
  defp ensure_guild(_guild_id), do: {:error, :guild_required}

  defp fetch_guild(guild_id) do
    case GuildManager.get(guild_id) do
      {:ok, guild} -> {:ok, guild}
      {:error, :not_found} -> {:error, :approval_required}
    end
  end

  defp ensure_not_friendly(owner_guild_id, other_guild_id) do
    if Relations.friendly?(owner_guild_id, other_guild_id),
      do: {:error, :owner_guild},
      else: :ok
  end

  defp ensure_attack_allowed(hit_info) do
    case Map.get(hit_info, :skill_id) do
      nil -> :ok
      skill_id -> ensure_targets_emperium(Catalog.by_id(skill_id))
    end
  end

  defp ensure_targets_emperium({:ok, %{target_emperium: true}}), do: :ok
  defp ensure_targets_emperium(_lookup), do: {:error, :skill_not_allowed}
end
