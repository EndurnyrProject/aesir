defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsAdrenalineTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.PartyBuff
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsAdrenaline
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsAdrenaline2
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    :ok = Catalog.reload()
  end

  test "a caster without an axe or mace fails before applying any status" do
    reject(&PartyBuff.apply/5)

    assert {:error, :wrong_weapon} = Interpreter.cast(player(), 111, 1, :self)
  end

  test "Adrenaline Rush passes caster-derived params and skips an ineligible weapon" do
    caster = player(1301)
    definition = BsAdrenaline.definition()

    expect(PartyBuff, :apply, fn ^caster, ^definition, 4, params, eligible? ->
      assert params == [val1: 4, caster_id: 1, duration: 120_000, own: [val2: 1]]
      assert eligible?.(player(1301))
      refute eligible?.(player(1201))
      :ok
    end)

    assert {:ok, ^caster} = BsAdrenaline.cast(caster, :self, 4, definition)
  end

  test "Advanced Adrenaline Rush marks the caster's own start and no party member's" do
    caster = %{player(1301) | party_id: 7}
    member = %{caster | character_id: 2}
    members = Map.new([1, 2], &{&1, Member.new(&1, "Member", 99, true, caster.map_name)})

    party = %PartyState{
      party_id: 7,
      name: "Party",
      leader_char_id: 1,
      exp_share: false,
      item_pickup_share: false,
      members: members
    }

    test = self()

    stub(PartyManager, :get, fn 7 -> {:ok, party} end)

    stub(UnitRegistry, :get_unit, fn
      :player, 1 -> {:ok, {PlayerState, caster, test}}
      :player, 2 -> {:ok, {PlayerState, member, test}}
    end)

    stub(StatusInterpreter, :apply_status, fn :player, id, :sc_adrenaline2, params ->
      send(test, {:started, id, params[:val2]})
      :ok
    end)

    assert {:ok, _paid} = Interpreter.cast(caster, 459, 1, :self)
    assert_received {:started, 1, 1}
    assert_received {:started, 2, nil}
  end

  test "Advanced Adrenaline Rush excludes ranged specialty weapons and two-handed staves" do
    accepted = BsAdrenaline2.definition().require_weapon

    for weapon <- [
          :bow,
          :revolver,
          :rifle,
          :gatling,
          :shotgun,
          :grenade_launcher,
          :huuma,
          :two_handed_staff
        ] do
      refute weapon in accepted
    end
  end

  @tag game_mode: :renewal
  test "Advanced Adrenaline Rush is complete behind its prerequisite gate" do
    caster = player(1301)
    definition = BsAdrenaline2.definition()

    expect(PartyBuff, :apply, fn ^caster, ^definition, 1, params, eligible? ->
      assert params == [val1: 1, caster_id: 1, duration: 150_000, own: [val2: 1]]
      assert eligible?.(player(1301))
      refute eligible?.(player(1701))
      :ok
    end)

    assert {:ok, ^caster} = BsAdrenaline2.cast(caster, :self, 1, definition)
  end

  defp player(weapon_id \\ nil) do
    character = %Character{
      id: 1,
      account_id: 1,
      name: "Blacksmith",
      class: 10,
      base_level: 99,
      job_level: 50,
      sex: "M",
      str: 10,
      agi: 10,
      vit: 10,
      int: 10,
      dex: 10,
      luk: 10,
      hp: 500,
      max_hp: 500,
      sp: 500,
      max_sp: 500,
      learned_skills: %{"111" => 5, "459" => 1}
    }

    state = PlayerState.new(character)
    %Stats{} = stats = state.stats
    %{state | stats: %Stats{stats | equipment: %Equipment{right_hand: weapon_id}}}
  end
end
