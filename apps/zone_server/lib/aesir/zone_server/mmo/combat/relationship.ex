defmodule Aesir.ZoneServer.Mmo.Combat.Relationship do
  @moduledoc """
  Relationship decisions over typed combatants and unit references, with an
  explicit versus context for player-versus-player hostility. Guild
  friendliness (equal guild or an alliance) is read from the node-local
  guild registry via `Aesir.ZoneServer.Guild.Relations.friendly?/2`; combat
  bans and attack immunity from `CombatPermissions`.
  """

  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typedoc "A field-owned predicate over a typed unit reference."
  @type ground_selector :: (Ref.t() -> boolean())

  @doc "Returns a combatant's social root."
  @spec social_root(Combatant.t()) :: Ref.t()
  def social_root(%Combatant{social_root: root}) when is_tuple(root) do
    if Ref.valid?(root), do: root, else: raise(ArgumentError, "invalid social root")
  end

  def social_root(%Combatant{unit_type: :homunculus}),
    do: raise(ArgumentError, "missing social root")

  def social_root(%Combatant{unit_type: unit_type, unit_id: unit_id}),
    do: Ref.new!(unit_type, unit_id)

  @doc "Returns a combatant's reward root, when it has one."
  @spec reward_root(Combatant.t()) :: {:player, pos_integer()} | nil
  def reward_root(%Combatant{reward_root: nil, unit_type: :player, unit_id: unit_id}),
    do: Ref.new!(:player, unit_id)

  def reward_root(%Combatant{reward_root: nil, unit_type: :mob}), do: nil

  def reward_root(%Combatant{reward_root: nil, unit_type: :homunculus}),
    do: raise(ArgumentError, "missing reward root")

  def reward_root(%Combatant{reward_root: root}) do
    if Ref.valid?(root) and elem(root, 0) == :player,
      do: root,
      else: raise(ArgumentError, "invalid reward root")
  end

  @typedoc "Versus context for player-vs-player hostility."
  @type versus ::
          :off
          | :gvg
          | {:gvg, noparty :: boolean()}
          | {:pvp, noparty :: boolean(), noguild :: boolean()}

  @doc "Returns whether two combatants are enemies on a PvE map."
  @spec enemy?(Combatant.t(), Combatant.t()) :: boolean()
  def enemy?(%Combatant{} = attacker, %Combatant{} = target) do
    enemy?(attacker, target, :off)
  end

  @doc """
  Returns whether two combatants are enemies under an explicit versus context.

  `:off` reproduces PvE behavior: player sides are never enemies. Under `:gvg`
  player sides are enemies unless they share a nonzero party or guild.
  `{:gvg, true}` removes party protection but keeps guild protection. Under
  `{:pvp, noparty, noguild}` party/guild protection applies unless the matching
  override is set. Mob and homunculus-vs-mob branches are identical across all
  contexts. Under a versus context a homunculus or a player's monster stands
  in its owner's party and guild, and in none while its owner is gone.

  A monster a player owns sides with its owner, and an ordinary monster never
  counts one as an enemy. A player, or a non-monster unit a player owns,
  counts a Flora or Marine Sphere as an enemy wherever the mode lets a
  player's side hit summons, its own summoner included, before any other side
  rule.

  While its owner is not on the server, a player's monster is judged as a
  monster of its own: an owned monster without a summon kind as an ordinary
  one, and a Flora or Marine Sphere as a summon that ordinary monsters and
  players count as an enemy. Such a summon counts ordinary monsters as
  enemies anywhere, and players and other summons only under a versus
  context, sparing those of the same owner while party protection holds.

  The check is directional: never an enemy when `attacker`'s master is banned
  from `target`'s master, or `target`'s master is immune to attacks
  (`CombatPermissions`).
  """
  @spec enemy?(Combatant.t(), Combatant.t(), versus()) :: boolean()
  def enemy?(%Combatant{} = attacker, %Combatant{} = target, versus) do
    owners = registered_owners([attacker, target], versus)
    attacker = affiliate(attacker, owners, versus)
    target = affiliate(target, owners, versus)

    side_enemy?(attacker, target, owners, versus) and
      not CombatPermissions.blocked?(attacker, target) and
      not CombatPermissions.immune?(attacker, target)
  end

  defp side_enemy?(attacker, target, owners, versus) do
    attacker_root = present_root(attacker, owners)
    target_root = present_root(target, owners)

    cond do
      summon_hit?(attacker, attacker_root, target, target_root) ->
        true

      Ref.equal?(attacker_root, target_root) ->
        false

      player_side?(attacker_root) ->
        not player_side?(target_root) or versus_enemy?(attacker, target, versus)

      lone_summon?(attacker, attacker_root) ->
        lone_summon_enemy?(attacker, target, target_root, versus)

      ordinary_monster?(attacker, attacker_root) ->
        ordinary_monster_enemy?(target, target_root)

      true ->
        player_side?(target_root)
    end
  end

  @doc """
  Returns whether `target` is on `attacker`'s own side under `versus`: the same
  social root (itself and the units it owns), a member of the same nonzero party
  unless a PvP or GvG map turns party protection off, or a member of the same
  or an allied guild unless a PvP map turns guild protection off. PvE maps
  keep both protections. An ordinary monster counts non-hostile monster targets
  as party members without a party ID. Never an ally when `attacker`'s master is banned from
  `target`'s master; attack immunity does not apply.
  """
  @spec ally?(Combatant.t(), Combatant.t(), versus()) :: boolean()
  def ally?(%Combatant{} = attacker, %Combatant{} = target, versus),
    do: on_side?(attacker, target, versus, [:party, :guild])

  @doc """
  Returns whether `target` is on `attacker`'s side as `ally?/3` reads it, with
  only the protections in `sides` counted: `[:party]` for a skill limited to
  the party, `[:party, :guild]` for one that also reaches the guild. The same
  social root always counts. A guild's own castle guardian or Emperium is on
  nobody's side outside GvG.
  """
  @spec on_side?(Combatant.t(), Combatant.t(), versus(), [:party | :guild]) :: boolean()
  def on_side?(%Combatant{} = attacker, %Combatant{} = target, versus, sides) do
    not dormant_guardian?(target, versus) and
      (Ref.equal?(social_root(attacker), social_root(target)) or
         (:party in sides and party_ally?(attacker, target, versus)) or
         (:guild in sides and friendly_guild?(attacker, target) and
            not match?({:pvp, _noparty, true}, versus))) and
      not CombatPermissions.blocked?(attacker, target)
  end

  defp dormant_guardian?(
         %Combatant{unit_type: :mob, social_root: root, guild_id: guild_id},
         versus
       )
       when is_integer(guild_id) and guild_id > 0,
       do: not player_side?(root) and not gvg?(versus)

  defp dormant_guardian?(_target, _versus), do: false

  defp gvg?(versus), do: versus == :gvg or match?({:gvg, _noparty}, versus)

  defp party_ally?(attacker, target, versus) do
    (same_party?(attacker, target) and not noparty?(versus)) or monster_party?(attacker, target)
  end

  defp monster_party?(
         %Combatant{unit_type: :mob} = attacker,
         %Combatant{unit_type: :mob} = target
       ) do
    owners = registered_owners([attacker, target], :off)

    ordinary_monster?(attacker, present_root(attacker, owners)) and
      not ordinary_monster_enemy?(target, present_root(target, owners))
  end

  defp monster_party?(_attacker, _target), do: false

  @doc "Returns whether a player may directly support the exact owned Homunculus."
  @spec direct_support?(Combatant.t(), Combatant.t()) :: boolean()
  def direct_support?(
        %Combatant{unit_type: :player} = caster,
        %Combatant{unit_type: :homunculus} = target
      ),
      do: Ref.equal?(social_root(caster), social_root(target))

  def direct_support?(%Combatant{}, %Combatant{}), do: false

  @doc "Returns whether an explicit ground-field selector chooses a typed unit."
  @spec ground_selected?(ground_selector(), Ref.t()) :: boolean()
  def ground_selected?(selector, target_ref) when is_function(selector, 1) do
    if Ref.valid?(target_ref) do
      selector.(target_ref) == true
    else
      raise ArgumentError, "invalid ground target reference"
    end
  end

  defp player_side?({:player, _unit_id}), do: true
  defp player_side?(_root), do: false

  # Each owner the check reads, from the registry once: its state, or nil when
  # it is not on the server. A monster's owner decides its side; any owner's
  # party and guild count only under a versus context.
  defp registered_owners(combatants, versus) do
    combatants
    |> Enum.flat_map(fn
      %Combatant{unit_type: :mob, social_root: {:player, owner_id}} ->
        [owner_id]

      %Combatant{unit_type: :homunculus, social_root: {:player, owner_id}}
      when versus != :off ->
        [owner_id]

      _unread ->
        []
    end)
    |> Enum.uniq()
    |> Map.new(fn owner_id ->
      case UnitRegistry.get_unit(:player, owner_id) do
        {:ok, {_module, owner_state, _pid}} -> {owner_id, owner_state}
        {:error, :not_found} -> {owner_id, nil}
      end
    end)
  end

  # Under a versus context a homunculus or a player's monster stands in its
  # owner's party and guild, and in none once the owner is gone.
  defp affiliate(combatant, _owners, :off), do: combatant

  defp affiliate(
         %Combatant{unit_type: type, social_root: {:player, owner_id}} = combatant,
         owners,
         _versus
       )
       when type in [:homunculus, :mob] do
    case Map.fetch!(owners, owner_id) do
      nil ->
        %{combatant | party_id: 0, guild_id: 0}

      owner_state ->
        %{
          combatant
          | party_id: Map.get(owner_state, :party_id, 0),
            guild_id: Map.get(owner_state, :guild_id, 0)
        }
    end
  end

  defp affiliate(combatant, _owners, _versus), do: combatant

  # A player's monster whose owner is not registered stands for itself.
  defp present_root(%Combatant{unit_type: :mob, unit_id: unit_id} = combatant, owners) do
    case social_root(combatant) do
      {:player, owner_id} = root ->
        if Map.fetch!(owners, owner_id), do: root, else: {:mob, unit_id}

      root ->
        root
    end
  end

  defp present_root(%Combatant{} = combatant, _owners), do: social_root(combatant)

  defp summon_hit?(attacker, attacker_root, target, target_root) do
    player_summon?(target, target_root) and target.summon_kind in [:flora, :sphere] and
      attacker.unit_type != :mob and player_side?(attacker_root) and
      Mechanics.mob_formulas().player_side_hits_summon?(target.summon_kind)
  end

  defp player_summon?(%Combatant{unit_type: :mob}, root), do: player_side?(root)
  defp player_summon?(%Combatant{}, _root), do: false

  defp ordinary_monster?(%Combatant{unit_type: :mob} = combatant, {:mob, _unit_id}),
    do: combatant.summon_kind not in [:flora, :sphere]

  defp ordinary_monster?(%Combatant{}, _root), do: false

  defp lone_summon?(%Combatant{unit_type: :mob} = combatant, {:mob, _unit_id}),
    do: combatant.summon_kind in [:flora, :sphere]

  defp lone_summon?(%Combatant{}, _root), do: false

  defp ordinary_monster_enemy?(target, target_root) do
    lone_summon?(target, target_root) or
      (player_side?(target_root) and not player_summon?(target, target_root))
  end

  # Summons of one absent owner share a party; nothing else shares one with them.
  defp lone_summon_enemy?(attacker, target, target_root, versus) do
    cond do
      ordinary_monster?(target, target_root) ->
        true

      versus == :off ->
        false

      lone_summon?(target, target_root) ->
        noparty?(versus) or not Ref.equal?(social_root(attacker), social_root(target))

      true ->
        player_side?(target_root)
    end
  end

  defp noparty?(versus),
    do: match?({:pvp, true, _noguild}, versus) or match?({:gvg, true}, versus)

  defp versus_enemy?(_attacker, _target, :off), do: false

  defp versus_enemy?(attacker, target, :gvg),
    do: versus_enemy?(attacker, target, {:gvg, false})

  defp versus_enemy?(attacker, target, {:gvg, noparty}),
    do: not ((same_party?(attacker, target) and not noparty) or friendly_guild?(attacker, target))

  defp versus_enemy?(attacker, target, {:pvp, noparty, noguild}) do
    party_protected? = same_party?(attacker, target) and not noparty
    guild_protected? = friendly_guild?(attacker, target) and not noguild
    not (party_protected? or guild_protected?)
  end

  defp same_party?(%{party_id: party_id}, %{party_id: party_id}) when party_id > 0, do: true
  defp same_party?(_attacker, _target), do: false

  defp friendly_guild?(attacker, target),
    do: Relations.friendly?(attacker.guild_id, target.guild_id)
end
