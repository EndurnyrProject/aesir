defmodule Aesir.ZoneServer.Mmo.StatusEffect.InterpreterDisplayTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Net.StatusChange
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Defender
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule TickExpiringStatus do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_tick_expiring,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:debuff],
      icon: :provoke

    @impl true
    def on_tick(_target, _instance, _context), do: :remove
  end

  # A staged id, so the ordered damage fold dispatches it; the registration
  # shadows the real status for this test only.
  defmodule AbsorbExpiringStatus do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_kyrie,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff],
      icon: :provoke

    @impl true
    def absorb_damage(_target, _instance, _hit_info, _context), do: :remove
  end

  defmodule DamageExpiringStatus do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_damage_expiring,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:debuff],
      icon: :provoke

    @impl true
    def on_damage(_target, _instance, _damage_info, _context), do: :remove
  end

  defmodule VetoStatus do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_veto,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff],
      icon: :provoke

    @impl true
    def on_apply(_target, _instance, _context), do: :remove
  end

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  describe "apply hook" do
    test "a genuine apply calls StatusDisplay.on_applied with the stored instance" do
      target_id = 1
      test_pid = self()

      setup_unit_mock(target_id)
      Registry.register_module(TickExpiringStatus)

      stub(StatusDisplay, :on_applied, fn unit_type, unit_id, status_id, instance ->
        send(test_pid, {:on_applied, unit_type, unit_id, status_id, instance})
        :ok
      end)

      assert :ok =
               Interpreter.apply_status(:player, target_id, :sc_test_tick_expiring,
                 duration: 30_000
               )

      assert_received {:on_applied, :player, ^target_id, :sc_test_tick_expiring, instance}
      assert is_integer(instance.expires_at)
    end

    test "the on_apply :remove veto does not call StatusDisplay.on_applied" do
      target_id = 1

      setup_unit_mock(target_id)
      Registry.register_module(VetoStatus)
      reject(&StatusDisplay.on_applied/4)

      assert :ok = Interpreter.apply_status(:player, target_id, :sc_test_veto)
      refute StatusStorage.has_status?(:player, target_id, :sc_test_veto)
    end
  end

  describe "remove hook" do
    test "a manual remove_status calls StatusDisplay.on_removed with the removed instance" do
      target_id = 1
      test_pid = self()

      setup_unit_mock(target_id)
      Registry.register_module(TickExpiringStatus)
      stub(StatusDisplay, :on_applied, fn _, _, _, _ -> :ok end)

      stub(StatusDisplay, :on_removed, fn unit_type, unit_id, status_id, instance ->
        send(test_pid, {:on_removed, unit_type, unit_id, status_id, instance})
        :ok
      end)

      :ok = Interpreter.apply_status(:player, target_id, :sc_test_tick_expiring)
      :ok = Interpreter.remove_status(:player, target_id, :sc_test_tick_expiring)

      assert_received {:on_removed, :player, ^target_id, :sc_test_tick_expiring, instance}
      assert instance.type == :sc_test_tick_expiring
    end

    test "a tick-driven expiry calls StatusDisplay.on_removed" do
      target_id = 1
      test_pid = self()

      setup_unit_mock(target_id)
      Registry.register_module(TickExpiringStatus)
      stub(StatusDisplay, :on_applied, fn _, _, _, _ -> :ok end)

      stub(StatusDisplay, :on_removed, fn unit_type, unit_id, status_id, _instance ->
        send(test_pid, {:on_removed, unit_type, unit_id, status_id})
        :ok
      end)

      :ok = Interpreter.apply_status(:player, target_id, :sc_test_tick_expiring)
      :ok = Interpreter.process_tick(:player, target_id, :sc_test_tick_expiring)

      assert_received {:on_removed, :player, ^target_id, :sc_test_tick_expiring}
      refute StatusStorage.has_status?(:player, target_id, :sc_test_tick_expiring)
    end

    test "an on_damage :remove calls StatusDisplay.on_removed" do
      target_id = 1
      test_pid = self()

      setup_unit_mock(target_id)
      Registry.register_module(DamageExpiringStatus)
      stub(StatusDisplay, :on_applied, fn _, _, _, _ -> :ok end)

      stub(StatusDisplay, :on_removed, fn _, _, status_id, _ ->
        send(test_pid, {:on_removed, status_id})
        :ok
      end)

      :ok = Interpreter.apply_status(:player, target_id, :sc_test_damage_expiring)
      Interpreter.on_damage(:player, target_id, %{damage: 100, element: :neutral})

      assert_received {:on_removed, :sc_test_damage_expiring}
    end

    test "an absorb_damage :remove calls StatusDisplay.on_removed" do
      target_id = 1
      test_pid = self()

      setup_unit_mock(target_id)
      Registry.register_module(AbsorbExpiringStatus)
      stub(StatusDisplay, :on_applied, fn _, _, _, _ -> :ok end)

      stub(StatusDisplay, :on_removed, fn _, _, status_id, _ ->
        send(test_pid, {:on_removed, status_id})
        :ok
      end)

      :ok = Interpreter.apply_status(:player, target_id, :sc_kyrie)
      Interpreter.absorb_damage(:player, target_id, 100, %{element: :neutral})

      assert_received {:on_removed, :sc_kyrie}
    end
  end

  describe "mob path" do
    test "a mob status apply and tick-expiry emit the same display hooks" do
      mob_id = 500
      test_pid = self()

      setup_unit_mock(mob_id)
      Registry.register_module(TickExpiringStatus)

      stub(StatusDisplay, :on_applied, fn :mob, ^mob_id, status_id, _ ->
        send(test_pid, {:on_applied, status_id})
        :ok
      end)

      stub(StatusDisplay, :on_removed, fn :mob, ^mob_id, status_id, _ ->
        send(test_pid, {:on_removed, status_id})
        :ok
      end)

      :ok = Interpreter.apply_status(:mob, mob_id, :sc_test_tick_expiring)
      assert_received {:on_applied, :sc_test_tick_expiring}

      :ok = Interpreter.process_tick(:mob, mob_id, :sc_test_tick_expiring)
      assert_received {:on_removed, :sc_test_tick_expiring}
    end
  end

  describe "end-to-end through Broadcast (tick expiry)" do
    test "Defender application and removal broadcast EFST 62 lifecycle" do
      target_id = 1
      test_pid = self()

      setup_unit_mock(target_id)
      Registry.register_module(Defender)

      stub(Aesir.ZoneServer.Unit.SpatialIndex, :get_unit_position, fn _type, _id ->
        {:ok, {100, 100, "prontera"}}
      end)

      stub(Aesir.ZoneServer.Unit.Broadcast, :to_in_range, fn _map,
                                                             _x,
                                                             _y,
                                                             _range,
                                                             packet,
                                                             _opts ->
        send(test_pid, {:broadcast, packet})
        :ok
      end)

      :ok = Interpreter.apply_status(:player, target_id, :sc_defender, val1: 3)
      assert_received {:broadcast, %StatusChange{unit_id: ^target_id, efst: 62, on: true}}

      :ok = Interpreter.remove_status(:player, target_id, :sc_defender)
      assert_received {:broadcast, %StatusChange{unit_id: ^target_id, efst: 62, on: false}}
    end

    test "a tick-driven expiry broadcasts StatusChange{on: false}" do
      target_id = 1
      test_pid = self()

      setup_unit_mock(target_id)
      Registry.register_module(TickExpiringStatus)

      stub(Aesir.ZoneServer.Unit.SpatialIndex, :get_unit_position, fn _type, _id ->
        {:ok, {100, 100, "prontera"}}
      end)

      stub(Aesir.ZoneServer.Unit.Broadcast, :to_in_range, fn _map,
                                                             _x,
                                                             _y,
                                                             _range,
                                                             packet,
                                                             _opts ->
        send(test_pid, {:broadcast, packet})
        :ok
      end)

      :ok = Interpreter.apply_status(:player, target_id, :sc_test_tick_expiring)
      assert_received {:broadcast, %Aesir.Net.StatusChange{on: true}}

      :ok = Interpreter.process_tick(:player, target_id, :sc_test_tick_expiring)
      assert_received {:broadcast, %Aesir.Net.StatusChange{on: false}}
    end
  end

  describe "Lex Aeterna mark (EFST 22)" do
    setup do
      setup_unit_mock(1)
      broadcast_to(self())
      :ok
    end

    for unit_type <- [:player, :mob] do
      test "a #{unit_type}'s mark shows on start and restart and clears on every end" do
        target = {unquote(unit_type), 1}
        hit = %{dmg_type: :physical, is_short: true, element: :neutral, skill_id: 28}

        mark!(target)
        mark!(target)
        assert 100 = absorb(target, 50, hit)
        assert_mark_cleared()
        assert 50 = absorb(target, 50, hit)

        mark!(target)
        remove(target, :sc_aeterna)
        assert_mark_cleared()

        mark!(target)
        expire(target, :sc_aeterna)
        assert_mark_cleared()

        mark!(target)
        assert :ok = apply_status(target, :sc_freeze, duration: 10_000)
        assert_mark_cleared()
        refute_received {:broadcast, %StatusChange{efst: 22}}
      end

      test "a #{unit_type}'s mark is resent on sight, and an icon-less one never shows" do
        target = {unquote(unit_type), 1}

        mark!(target)

        assert [%StatusChange{unit_id: 1, efst: 22, on: true, total_ms: 600_000}] =
                 active_icons(target)

        remove(target, :sc_aeterna)
        assert_mark_cleared()

        assert :ok = apply_status(target, :sc_aeterna, flag: StatusEntry.no_icon_flag())
        assert active_icons(target) == []
        remove(target, :sc_aeterna)
        refute_received {:broadcast, %StatusChange{}}
      end
    end

    test "a marked monster shows no icon of its other statuses" do
      target = {:mob, 1}

      assert :ok = apply_status(target, :sc_provoke, val1: 1, duration: 30_000)
      refute_received {:broadcast, %StatusChange{}}

      mark!(target)
      assert [%StatusChange{efst: 22}] = active_icons(target)
    end
  end

  defp mark!(target) do
    assert :ok = apply_status(target, :sc_aeterna, duration: 600_000)

    assert_received {:broadcast, %StatusChange{unit_id: 1, efst: 22, on: true, total_ms: 600_000}}
  end

  defp assert_mark_cleared do
    assert_received {:broadcast, %StatusChange{unit_id: 1, efst: 22, on: false}}
  end

  defp apply_status({type, id}, status_id, params),
    do: Interpreter.apply_status(type, id, status_id, params)

  defp remove({type, id}, status_id), do: Interpreter.remove_status(type, id, status_id)
  defp absorb({type, id}, damage, hit), do: Interpreter.absorb_damage(type, id, damage, hit)
  defp active_icons({type, id}), do: StatusDisplay.active_icons(type, id)

  defp expire({type, id}, status_id) do
    entry = StatusStorage.get_status(type, id, status_id)
    assert Interpreter.expire_status_if_current(type, id, status_id, entry)
  end

  defp broadcast_to(test_pid) do
    stub(SpatialIndex, :get_unit_position, fn _type, _id -> {:ok, {100, 100, "prontera"}} end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet, _opts ->
      send(test_pid, {:broadcast, packet})
      :ok
    end)
  end

  defp setup_unit_mock(unit_id) do
    stub(UnitRegistry, :get_unit_info, fn _unit_type, _unit_id ->
      {:ok,
       %{
         unit_id: unit_id,
         unit_type: :player,
         race: :human,
         element: :neutral,
         element_level: 1,
         boss_flag: false,
         size: :medium,
         stats: %{max_hp: 1000, max_sp: 100, hp: 800, sp: 80, level: 50, base_level: 50}
       }}
    end)

    stub(Aesir.ZoneServer.Mmo.StatusEffect.Resistance, :roll_success, fn _ -> true end)
  end
end
