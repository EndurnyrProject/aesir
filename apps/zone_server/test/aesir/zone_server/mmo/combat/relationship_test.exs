defmodule Aesir.ZoneServer.Mmo.Combat.RelationshipTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.Relationship
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.Renewal
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  test "validates canonical typed unit references" do
    assert {:ok, {:homunculus, 42}} = Ref.new(:homunculus, 42)
    assert {:error, :invalid_unit_type} = Ref.new(:invalid, 42)
    assert {:error, :invalid_unit_id} = Ref.new(:homunculus, 0)

    for ref <- [nil, :homunculus, {}, {:invalid, 42}, {:homunculus, 0}, {:homunculus, "42"}] do
      refute Ref.valid?(ref)
    end

    assert Ref.equal?({:homunculus, 42}, {:homunculus, 42})

    for {left, right} <- [
          {nil, nil},
          {:homunculus, nil},
          {{:homunculus, 0}, {:homunculus, 0}},
          {{:invalid, 42}, {:invalid, 42}}
        ] do
      refute Ref.equal?(left, right)
    end
  end

  test "rejects invalid Homunculus ids and relationship roots" do
    for unit_id <- [nil, 0, -1, "42"] do
      assert {:error, "Invalid combatant relationship roots"} =
               Combatant.new(%{
                 unit_type: :homunculus,
                 unit_id: unit_id,
                 social_root: {:player, 10},
                 reward_root: {:player, 10}
               })
    end

    for {social_root, reward_root} <- [
          {nil, {:player, 10}},
          {{:player, 10}, nil},
          {{:player, 10}, {:player, 20}},
          {{:player, 0}, {:player, 10}},
          {{:player, "10"}, {:player, 10}},
          {{:mob, 10}, {:player, 10}}
        ] do
      assert {:error, "Invalid combatant relationship roots"} =
               Combatant.new(%{
                 unit_type: :homunculus,
                 unit_id: 42,
                 social_root: social_root,
                 reward_root: reward_root
               })
    end
  end

  test "owner and companion are neutral while player sides are hostile to mobs" do
    owner = player(10)
    companion = homunculus(100, 10)
    foreign_player = player(20)
    foreign_companion = homunculus(200, 20)
    mob = mob(300)

    refute Relationship.enemy?(owner, companion)
    refute Relationship.enemy?(companion, owner)
    refute Relationship.enemy?(foreign_player, companion)
    refute Relationship.enemy?(companion, foreign_player)
    refute Relationship.enemy?(companion, foreign_companion)
    assert Relationship.enemy?(companion, mob)
    assert Relationship.enemy?(mob, companion)
    refute Targeting.enemy?(owner, companion)
    assert {:error, :invalid_target} = Targeting.validate_enemy(owner, companion)
    assert {:error, :invalid_target} = Targeting.validate_enemy(companion, owner)
    assert {:error, :invalid_target} = Targeting.validate_enemy(foreign_player, companion)
    assert {:error, :invalid_target} = Targeting.validate_enemy(companion, foreign_player)
    assert :ok = Targeting.validate_enemy(companion, mob)
    assert :ok = Targeting.validate_enemy(mob, companion)
  end

  test "only the exact owner may directly support a companion" do
    owner = player(10)
    companion = homunculus(100, 10)
    foreign_player = player(20)

    assert Relationship.direct_support?(owner, companion)
    refute Relationship.direct_support?(foreign_player, companion)
    assert Targeting.direct_support?(owner, companion)
  end

  test "ground selection is determined by its explicit typed selector" do
    companion = homunculus(100, 10)
    target_ref = {:homunculus, 100}

    owner_only = fn
      {:homunculus, 100} -> true
      _target -> false
    end

    assert Relationship.ground_selected?(owner_only, target_ref)
    refute Relationship.ground_selected?(owner_only, {:homunculus, 101})
    assert Targeting.ground_selected?(owner_only, target_ref)
    assert Ref.equal?(target_ref, {:homunculus, companion.unit_id})
  end

  test "player and ordinary mob roots preserve current ownership semantics" do
    player = player(10)
    owned_mob = mob(300)

    assert Relationship.social_root(player) == {:player, 10}
    assert Relationship.reward_root(player) == {:player, 10}
    assert Relationship.social_root(owned_mob) == {:mob, 300}
    assert Relationship.reward_root(owned_mob) == nil
    assert Relationship.enemy?(owned_mob, player)
  end

  test "enemy?/2 is the :off PvE entry across the whole matrix" do
    pairs = [
      {player(10), player(10)},
      {player(10), player(20)},
      {player(10), homunculus(100, 10)},
      {homunculus(100, 10), homunculus(200, 20)},
      {homunculus(100, 10), mob(300)},
      {mob(300), player(10)},
      {mob(300), mob(301)},
      {player(10, party_id: 7), player(20, party_id: 7)},
      {player(10, guild_id: 3), player(20, guild_id: 3)}
    ]

    for {attacker, target} <- pairs do
      assert Relationship.enemy?(attacker, target) ==
               Relationship.enemy?(attacker, target, :off)
    end
  end

  test "versus matrix: same social root is never an enemy in any context" do
    owner = player(10)
    companion = homunculus(100, 10)

    for versus <-
          [
            :off,
            :gvg,
            {:pvp, false, false},
            {:pvp, true, false},
            {:pvp, false, true},
            {:pvp, true, true}
          ] do
      refute Relationship.enemy?(player(10), player(10), versus)
      refute Relationship.enemy?(owner, companion, versus)
      refute Relationship.enemy?(companion, owner, versus)
    end
  end

  test "versus matrix: same nonzero party protects under gvg and pvp unless noparty" do
    attacker = player(10, party_id: 7)
    target = player(20, party_id: 7)

    refute Relationship.enemy?(attacker, target, :gvg)
    refute Relationship.enemy?(attacker, target, {:pvp, false, false})
    refute Relationship.enemy?(attacker, target, {:pvp, false, true})
    assert Relationship.enemy?(attacker, target, {:pvp, true, false})
    assert Relationship.enemy?(attacker, target, {:pvp, true, true})
    refute Relationship.enemy?(attacker, target, :off)
  end

  test "versus matrix: same nonzero guild protects under gvg and pvp unless noguild" do
    attacker = player(10, guild_id: 3)
    target = player(20, guild_id: 3)

    refute Relationship.enemy?(attacker, target, :gvg)
    refute Relationship.enemy?(attacker, target, {:pvp, false, false})
    refute Relationship.enemy?(attacker, target, {:pvp, true, false})
    assert Relationship.enemy?(attacker, target, {:pvp, false, true})
    assert Relationship.enemy?(attacker, target, {:pvp, true, true})
    refute Relationship.enemy?(attacker, target, :off)
  end

  test "versus matrix: allied guilds are friendly per Relations.friendly?/2" do
    attacker = player(10, guild_id: 1)
    target = player(20, guild_id: 2)

    stub(Relations, :friendly?, fn 1, 2 -> true end)
    refute Relationship.enemy?(attacker, target, :gvg)
    refute Relationship.enemy?(attacker, target, {:pvp, false, false})
    assert Relationship.enemy?(attacker, target, {:pvp, false, true})

    stub(Relations, :friendly?, fn 1, 2 -> false end)
    assert Relationship.enemy?(attacker, target, :gvg)
    assert Relationship.enemy?(attacker, target, {:pvp, false, false})
    assert Relationship.enemy?(attacker, target, {:pvp, false, true})
  end

  test "versus matrix: gvg protection is unconditional while pvp overrides apply per flag" do
    same_party = {player(10, party_id: 7), player(20, party_id: 7)}
    same_guild = {player(10, guild_id: 3), player(20, guild_id: 3)}

    for {attacker, target} <- [same_party, same_guild] do
      refute Relationship.enemy?(attacker, target, :gvg)
    end

    {party_a, party_b} = same_party
    assert Relationship.enemy?(party_a, party_b, {:pvp, true, false})

    {guild_a, guild_b} = same_guild
    assert Relationship.enemy?(guild_a, guild_b, {:pvp, false, true})

    {a, b} = {player(10, party_id: 7, guild_id: 3), player(20, party_id: 7, guild_id: 3)}
    assert Relationship.enemy?(a, b, {:pvp, true, true})
    {c, d} = {player(10, party_id: 7), player(20, party_id: 7, guild_id: 3)}
    refute Relationship.enemy?(c, d, {:pvp, false, true})
  end

  test "versus matrix: zero party/guild ids never protect" do
    attacker = player(10)
    target = player(20)

    assert Relationship.enemy?(attacker, target, :gvg)
    assert Relationship.enemy?(attacker, target, {:pvp, false, false})
    assert Relationship.enemy?(attacker, target, {:pvp, true, false})

    one_sided_party = {player(10, party_id: 7), player(20)}
    one_sided_guild = {player(10, guild_id: 3), player(20)}

    for {a, b} <- [one_sided_party, one_sided_guild] do
      assert Relationship.enemy?(a, b, :gvg)
      assert Relationship.enemy?(a, b, {:pvp, false, false})
    end
  end

  test "versus matrix: mob and homunculus branches are identical to :off" do
    player_side = player(10)
    companion = homunculus(100, 10)
    mob = mob(300)
    other_mob = mob(301)

    for versus <- [:gvg, {:pvp, false, false}, {:pvp, true, true}] do
      for {attacker, target} <- [
            {mob, player_side},
            {player_side, mob},
            {companion, mob},
            {mob, companion},
            {mob, other_mob}
          ] do
        assert Relationship.enemy?(attacker, target, versus) ==
                 Relationship.enemy?(attacker, target, :off)
      end

      refute Relationship.enemy?(mob, other_mob, versus)
    end
  end

  describe "ally?/3" do
    test "self and the units it owns are allies in every context" do
      for versus <- [:off, :gvg, {:pvp, true, true}] do
        assert Relationship.ally?(player(10), player(10), versus)
        assert Relationship.ally?(player(10), homunculus(100, 10), versus)
      end
    end

    test "a party member is an ally unless the PvP map turns party protection off" do
      caster = player(10, party_id: 7)
      member = player(20, party_id: 7)

      assert Relationship.ally?(caster, member, :off)
      assert Relationship.ally?(caster, member, :gvg)
      assert Relationship.ally?(caster, member, {:pvp, false, true})
      refute Relationship.ally?(caster, member, {:pvp, true, false})
    end

    test "a guild member or allied guild is an ally unless the PvP map turns guilds off" do
      stub(Relations, :friendly?, fn 1, 2 -> true end)
      caster = player(10, guild_id: 1)
      ally = player(20, guild_id: 2)

      assert Relationship.ally?(caster, ally, :off)
      assert Relationship.ally?(caster, ally, :gvg)
      assert Relationship.ally?(caster, ally, {:pvp, true, false})
      refute Relationship.ally?(caster, ally, {:pvp, false, true})
    end

    test "strangers, zero ids and monsters are not allies" do
      refute Relationship.ally?(player(10), player(20), :off)
      refute Relationship.ally?(player(10, party_id: 0), player(20, party_id: 0), :off)
      refute Relationship.ally?(player(10), mob(300), :off)
    end

    test "a monster carrying the caster's guild is an ally" do
      guardian = build(:mob_combatant, unit_id: 300, guild_id: 3)
      assert Relationship.ally?(player(10, guild_id: 3), guardian, :gvg)
    end

    test "a guild's guardian is nobody's ally outside GvG, a member's summon still is" do
      guardian = build(:mob_combatant, unit_id: 300, guild_id: 3)
      caster = player(10, guild_id: 3)

      refute Relationship.ally?(caster, guardian, :off)
      refute Relationship.ally?(caster, guardian, {:pvp, false, false})

      summon = %{guardian | social_root: {:player, 20}}
      assert Relationship.ally?(caster, summon, :off)
    end
  end

  describe "on_side?/4" do
    test "a party-only reach takes self and the party but not the guild" do
      stub(Relations, :friendly?, fn 1, 1 -> true end)
      caster = player(10, party_id: 7, guild_id: 1)

      assert Relationship.on_side?(caster, caster, :off, [:party])
      assert Relationship.on_side?(caster, player(20, party_id: 7), :off, [:party])
      refute Relationship.on_side?(caster, player(30, guild_id: 1), :off, [:party])
      assert Relationship.on_side?(caster, player(30, guild_id: 1), :off, [:party, :guild])
    end
  end

  test "GvG noparty removes only party protection, not ownership or guild protection" do
    caster = player(10, party_id: 7, guild_id: 1)
    party_member = player(20, party_id: 7)

    refute Relationship.enemy?(caster, party_member, {:gvg, false})
    assert Relationship.ally?(caster, party_member, {:gvg, false})
    assert Relationship.enemy?(caster, party_member, {:gvg, true})
    refute Relationship.ally?(caster, party_member, {:gvg, true})

    stub(Relations, :friendly?, fn
      1, guild_id when guild_id in [1, 2] -> true
      _, _ -> false
    end)

    for target <- [
          caster,
          homunculus(100, 10),
          player(30, guild_id: 1),
          player(40, party_id: 7, guild_id: 2)
        ] do
      refute Relationship.enemy?(caster, target, {:gvg, true})
      assert Relationship.ally?(caster, target, {:gvg, true})
    end

    refute Relationship.enemy?(caster, player(50), :off)
    assert Relationship.enemy?(caster, mob(300), {:gvg, true})
  end

  describe "a player's summon" do
    setup [:setup_ets_tables, :register_summon_owners]

    test "a player's summon carries its owner's social root and its kind, never a reward root" do
      summon = summon(300, 10, :flora)

      assert summon.social_root == {:player, 10}
      assert summon.summon_kind == :flora
      assert Relationship.reward_root(summon) == nil

      for {social_root, reward_root, summon_kind} <- [
            {{:player, 10}, {:player, 10}, :flora},
            {{:player, 0}, nil, :flora}
          ] do
        assert {:error, "Invalid combatant relationship roots"} =
                 Combatant.new(%{
                   unit_type: :mob,
                   unit_id: 300,
                   social_root: social_root,
                   reward_root: reward_root,
                   summon_kind: summon_kind
                 })
      end
    end

    test "an ordinary monster never counts a player's summon as an enemy" do
      for kind <- [:flora, :sphere], versus <- [:off, {:pvp, false, false}] do
        refute Relationship.enemy?(mob(300), summon(400, 10, kind), versus)
      end
    end

    test "a player's summon counts an ordinary monster as an enemy" do
      for kind <- [:flora, :sphere] do
        assert Relationship.enemy?(summon(400, 10, kind), mob(300))
      end
    end

    test "the owner and another player may hit a Flora off versus ground only where the mode allows it" do
      flora = summon(400, 10, :flora)

      stub(Mechanics, :mob_formulas, fn -> PreRenewal end)
      assert Relationship.enemy?(player(10), flora)
      assert Relationship.enemy?(player(20), flora)

      stub(Mechanics, :mob_formulas, fn -> Renewal end)
      refute Relationship.enemy?(player(10), flora)
      refute Relationship.enemy?(player(20), flora)
    end

    test "a homunculus counts a Flora as an enemy only where the mode allows it" do
      flora = summon(400, 10, :flora)

      stub(Mechanics, :mob_formulas, fn -> PreRenewal end)
      assert Relationship.enemy?(homunculus(100, 10), flora)
      assert Relationship.enemy?(homunculus(200, 20), flora)

      stub(Mechanics, :mob_formulas, fn -> Renewal end)
      refute Relationship.enemy?(homunculus(100, 10), flora)
      refute Relationship.enemy?(homunculus(200, 20), flora)
    end

    test "a monster summon never uses the player hit rule" do
      stub(Mechanics, :mob_formulas, fn -> PreRenewal end)

      refute Relationship.enemy?(summon(400, 10, :flora), summon(401, 10, :sphere))
      refute Relationship.enemy?(summon(500, 20, :flora), summon(400, 10, :flora))
    end

    test "two players' Floras are not enemies on PvE ground" do
      flora = summon(400, 10, :flora)
      other_flora = summon(500, 20, :flora)

      refute Relationship.enemy?(flora, other_flora)
      refute Relationship.enemy?(other_flora, flora)
    end

    test "a summon's state resolves to its owner in its combatant and in targeting" do
      flora_state = build(:mob_state, instance_id: 400, owner_player_id: 10, summon_kind: :flora)
      mob_state = build(:mob_state, instance_id: 300)
      flora = MobState.to_combatant(flora_state)

      assert %{social_root: {:player, 10}, master_root: {:player, 10}, summon_kind: :flora} =
               flora

      assert Relationship.reward_root(flora) == nil

      assert :ok = Targeting.validate_enemy(flora_state, mob_state)
      assert {:error, :invalid_target} = Targeting.validate_enemy(mob_state, flora_state)
      assert :ok = Targeting.validate_enemy(flora, MobState.to_combatant(mob_state))

      assert {:error, :invalid_target} =
               Targeting.validate_enemy(MobState.to_combatant(mob_state), flora)

      stub(Mechanics, :mob_formulas, fn -> PreRenewal end)
      assert :ok = Targeting.validate_enemy(player(20), flora)
    end

    test "an owned monster without a summon kind sides with its owner and gets no hit permission" do
      stub(Mechanics, :mob_formulas, fn -> PreRenewal end)
      owned_state = build(:mob_state, instance_id: 400, owner_player_id: 10)
      owned = MobState.to_combatant(owned_state)

      assert %{social_root: {:player, 10}, summon_kind: nil} = owned
      assert Relationship.reward_root(owned) == nil
      refute Relationship.enemy?(player(10), owned)
      refute Relationship.enemy?(player(20), owned)
      refute Relationship.enemy?(mob(300), owned)

      assert {:error, :invalid_target} =
               Targeting.validate_enemy(build(:mob_state, instance_id: 300), owned_state)
    end

    test "a stranger may hit a Flora once its owner is gone, even where the mode forbids it" do
      stub(Mechanics, :mob_formulas, fn -> Renewal end)
      flora = summon(400, 10, :flora)

      refute Relationship.enemy?(player(20), flora)
      :ok = UnitRegistry.unregister_player(10)
      assert Relationship.enemy?(player(20), flora)
    end

    test "an ordinary monster turns on a Flora once its owner is gone, never on a kindless one" do
      flora = summon(400, 10, :flora)
      owned = summon(401, 10, nil)

      refute Relationship.enemy?(mob(300), flora)
      :ok = UnitRegistry.unregister_player(10)
      assert Relationship.enemy?(mob(300), flora)
      refute Relationship.enemy?(mob(300), owned)
    end

    test "a Flora fights monsters anywhere and players only on versus ground, owner gone or not" do
      flora = summon(400, 10, :flora)

      for owner_gone? <- [false, true] do
        if owner_gone?, do: UnitRegistry.unregister_player(10)

        assert Relationship.enemy?(flora, mob(300))
        assert Relationship.enemy?(flora, mob(300), {:pvp, false, false})
        refute Relationship.enemy?(flora, player(20))
        assert Relationship.enemy?(flora, player(20), {:pvp, false, false})
      end
    end

    test "Floras whose owners are gone fight on versus ground only, an owner's own spared by party" do
      flora = summon(400, 10, :flora)
      sibling = summon(401, 10, :sphere)
      other = summon(500, 20, :flora)
      :ok = UnitRegistry.unregister_player(10)
      :ok = UnitRegistry.unregister_player(20)

      refute Relationship.enemy?(flora, other)
      assert Relationship.enemy?(flora, other, {:pvp, false, false})
      refute Relationship.enemy?(flora, sibling, {:pvp, false, false})
      assert Relationship.enemy?(flora, sibling, {:pvp, true, false})
    end
  end

  describe "a summon target under combat permissions" do
    setup :setup_ets_tables

    test "a banned or immune master still refuses a summon target" do
      stub(Mechanics, :mob_formulas, fn -> PreRenewal end)
      owner = register_player([])
      immune_owner = register_player(attack_immune: true)
      banned = register_player(combat_bans: MapSet.new([:pvp]))
      stranger = register_player([])

      assert Relationship.enemy?(stranger, summon(400, owner.unit_id, :flora))
      refute Relationship.enemy?(banned, summon(400, owner.unit_id, :flora))
      refute Relationship.enemy?(stranger, summon(500, immune_owner.unit_id, :flora))
    end
  end

  defp register_summon_owners(_context) do
    for id <- [10, 20], do: register_player(character_id: id)
    :ok
  end

  defp register_player(attrs) do
    player = build(:player_state, attrs)
    :ok = UnitRegistry.register_player(player, self())
    player(player.character_id)
  end

  defp player(id, overrides \\ []),
    do: build(:player_combatant, Keyword.put(overrides, :unit_id, id))

  defp mob(id), do: build(:mob_combatant, unit_id: id)

  defp summon(id, owner_id, kind) do
    build(:mob_combatant,
      unit_id: id,
      social_root: {:player, owner_id},
      master_root: {:player, owner_id},
      summon_kind: kind
    )
  end

  defp homunculus(id, owner_id) do
    Combatant.new!(%{
      unit_type: :homunculus,
      unit_id: id,
      social_root: {:player, owner_id},
      reward_root: {:player, owner_id}
    })
  end
end
