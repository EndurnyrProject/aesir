defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectPartyBuffsTest do
  @moduledoc """
  Party-wide buffs show one effect per recipient, around that recipient, with
  the recipient's own start result; the area buffs (Angelus, Gloria,
  Magnificat and the renewal Impositio and Suffragium) show success before the
  start, and only for recipients within the area size of the caster.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlAngelus
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsAdrenaline
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrGloria
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrImpositio
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrSuffragium
  alias Aesir.ZoneServer.Mmo.Skills.Sniper.SnWindwalk
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @party_id 10
  @axe 1301
  @knife 1201

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn map, x, y, range, %SkillEffect{} = packet ->
      send(test_pid, {:effect, {map, x, y, range}, packet})
      :ok
    end)

    :ok
  end

  test "each recipient's effect carries that recipient's start result" do
    caster = register(player(1, 100, 100, @axe))
    register(player(2, 103, 100, @axe))
    refusing = register(player(3, 100, 103, @axe))
    :ok = StatusStorage.apply_status(:player, refusing.character_id, :sc_decreaseagi)
    stub_party([1, 2, 3])

    assert {:ok, ^caster} = BsAdrenaline.cast(caster, :self, 1, BsAdrenaline.definition())

    assert results(111) == %{1 => 1, 2 => 1, 3 => 0}
    refute StatusStorage.has_status?(:player, 3, :sc_adrenaline)
  end

  test "a recipient is the source of its own effect" do
    caster = register(player(1, 100, 100))
    register(player(2, 105, 100))
    stub_party([1, 2])

    assert {:ok, ^caster} = AlAngelus.cast(caster, :self, 3, AlAngelus.definition())

    assert_receive {:effect, _origin, %SkillEffect{skill_id: 33, target_id: 2} = member_effect}
    assert %{src_id: 2, level: 3, result: 1} = member_effect
    assert_receive {:effect, _origin, %SkillEffect{skill_id: 33, target_id: 1, src_id: 1}}
  end

  test "a member's effect is broadcast around that member" do
    stub(Config, :view_range, fn -> 5 end)
    caster = register(player(1, 100, 100))
    register(player(2, 112, 100))
    stub_party([1, 2])

    assert {:ok, ^caster} = SnWindwalk.cast(caster, :self, 1, SnWindwalk.definition())

    assert_receive {:effect, {"prontera", 112, 100, 5},
                    %SkillEffect{skill_id: 383, src_id: 2, target_id: 2, result: 1}}

    assert_receive {:effect, {"prontera", 100, 100, 5}, %SkillEffect{target_id: 1}}
  end

  test "the weapon gate decides whether a member gets an effect" do
    caster = register(player(1, 100, 100, @axe))
    register(player(2, 103, 100, @axe))
    register(player(3, 100, 103))
    stub_party([1, 2, 3])

    assert {:ok, ^caster} = BsAdrenaline.cast(caster, :self, 1, BsAdrenaline.definition())

    assert results(111) == %{1 => 1, 2 => 1}
    refute StatusStorage.has_status?(:player, 3, :sc_adrenaline)
  end

  test "a caster without the required weapon gets no effect while armed members still do" do
    caster = register(player(1, 100, 100))
    register(player(2, 103, 100, @axe))
    stub_party([1, 2])

    assert {:ok, ^caster} = BsAdrenaline.cast(caster, :self, 1, BsAdrenaline.definition())

    assert results(111) == %{2 => 1}
    refute StatusStorage.has_status?(:player, 1, :sc_adrenaline)

    solo = %{caster | party_id: 0}
    assert {:ok, ^solo} = BsAdrenaline.cast(solo, :self, 1, BsAdrenaline.definition())
    assert results(111) == %{}
  end

  test "a member holding the required weapon in the left hand passes the weapon gate" do
    caster = register(player(1, 100, 100, @axe))
    dual_wielder = player(2, 103, 100, @knife)
    register(put_in(dual_wielder.stats.equipment.left_hand, @axe))
    stub_party([1, 2])

    assert {:ok, ^caster} = BsAdrenaline.cast(caster, :self, 1, BsAdrenaline.definition())

    assert Map.has_key?(results(111), 2)
  end

  test "on a versus map without parties no member is buffed, only the caster" do
    :ok = MapFlags.set_runtime("prontera", :pvp, true)
    :ok = MapFlags.set_runtime("prontera", :pvp_noparty, true)
    caster = register(player(1, 100, 100, @axe))
    register(player(2, 103, 100, @axe))
    stub_party([1, 2])

    assert {:ok, ^caster} = BsAdrenaline.cast(caster, :self, 1, BsAdrenaline.definition())
    assert {:ok, ^caster} = AlAngelus.cast(caster, :self, 1, AlAngelus.definition())

    assert results(111) == %{1 => 1}
    assert results(33) == %{1 => 1}
    refute StatusStorage.has_status?(:player, 2, :sc_adrenaline)
    refute StatusStorage.has_status?(:player, 2, :sc_angelus)
  end

  test "an invisible player in the party is neither buffed nor shown an effect" do
    caster = register(player(1, 100, 100, @axe))
    register(%{player(2, 103, 100, @axe) | option: Option.id(:invisible)})
    register(player(3, 100, 103, @axe))
    stub_party([1, 2, 3])

    assert {:ok, ^caster} = BsAdrenaline.cast(caster, :self, 1, BsAdrenaline.definition())
    assert {:ok, ^caster} = AlAngelus.cast(caster, :self, 1, AlAngelus.definition())

    assert results(111) == %{1 => 1, 3 => 1}
    assert results(33) == %{1 => 1, 3 => 1}

    hidden = %{caster | option: Option.id(:invisible)}
    :ok = UnitRegistry.update_unit_state(:player, 1, hidden)
    assert {:ok, ^hidden} = AlAngelus.cast(hidden, :self, 1, AlAngelus.definition())
    assert results(33) == %{3 => 1}
  end

  @tag game_mode: :pre_renewal
  test "a single-target cast on a homunculus starts the status and shows its effect there" do
    caster = register(player(1, 100, 100))
    gid = 5_001

    homunculus =
      build(:homunculus_state,
        id: gid,
        world_gid: gid,
        owner_character_id: 1,
        lifecycle: :active,
        hp: 100,
        map_name: "prontera",
        x: 101,
        y: 100
      )

    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())
    :ok = SpatialIndex.add_unit(:homunculus, gid, 101, 100, "prontera")

    for {module, status} <- [{PrImpositio, :sc_impositio}, {PrSuffragium, :sc_suffragium}] do
      definition = module.definition()
      assert {:ok, ^caster} = module.cast(caster, {:unit, {:homunculus, gid}}, 1, definition)
      skill_id = definition.id

      assert_receive {:effect, {"prontera", 101, 100, _range},
                      %SkillEffect{skill_id: ^skill_id, src_id: 1, target_id: ^gid, result: 1}}

      assert StatusStorage.has_status?(:homunculus, gid, status)
    end
  end

  @tag game_mode: :renewal
  test "an area buff shows success within the area size and no effect beyond it" do
    test_pid = self()

    stub(StatusInterpreter, :apply_status, fn :player, id, :sc_gloria, _params ->
      send(test_pid, {:started, id})
      {:error, :prevented}
    end)

    caster = register(player(1, 100, 100))
    register(player(2, 114, 100))
    register(player(3, 100, 116))
    stub_party([1, 2, 3])

    assert {:ok, ^caster} = PrGloria.cast(caster, :self, 1, PrGloria.definition())

    assert results(75) == %{1 => 1, 2 => 1}
    for id <- [1, 2, 3], do: assert_received({:started, ^id})
  end

  defp results(skill_id) do
    receive_results(skill_id, %{})
  end

  defp receive_results(skill_id, acc) do
    receive do
      {:effect, _origin, %SkillEffect{skill_id: ^skill_id, target_id: id, result: result}} ->
        refute Map.has_key?(acc, id), "two effects on #{id}"
        receive_results(skill_id, Map.put(acc, id, result))
    after
      0 -> acc
    end
  end

  defp stub_party(member_ids) do
    party = %PartyState{
      party_id: @party_id,
      name: "Buffs",
      leader_char_id: hd(member_ids),
      exp_share: false,
      item_pickup_share: false,
      members: Map.new(member_ids, &{&1, Member.new(&1, "Char#{&1}", 99, true, "prontera")})
    }

    stub(PartyManager, :get, fn @party_id -> {:ok, party} end)
  end

  defp player(id, x, y, weapon \\ 0) do
    player =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Buffed#{id}",
        sex: "M",
        class: 10,
        base_level: 99,
        job_level: 50,
        str: 10,
        agi: 10,
        vit: 10,
        int: 10,
        dex: 10,
        luk: 10,
        hp: 500,
        sp: 500,
        last_map: "prontera",
        last_x: x,
        last_y: y,
        party_id: @party_id
      })

    put_in(player.stats.equipment.right_hand, weapon)
  end

  defp register(%PlayerState{} = player) do
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
