defmodule Aesir.ZoneServer.Mmo.Skills.Npc.StatusAttackFamilyTest do
  @moduledoc """
  Cross-module coverage for the eight weapon-class NPC status-attack skills:
  each is a weapon-class hit in the documented element, delegates to
  `StatusStrike` for its status atom, and that status atom has a registered
  effect module.
  """

  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcBleeding
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcBlindattack
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcCurseattack
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcPoison
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcSilenceattack
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcSleepattack
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcStunattack
  alias Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrike
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 3000
  @caster_id 999

  @family [
    {NpcStunattack, 179, :npc_stunattack, :neutral, :sc_stun},
    {NpcPoison, 176, :npc_poison, :neutral, :sc_poison},
    {NpcBlindattack, 177, :npc_blindattack, :neutral, :sc_blind},
    {NpcCurseattack, 181, :npc_curseattack, :shadow, :sc_curse},
    {NpcSilenceattack, 178, :npc_silenceattack, :neutral, :sc_silence},
    {NpcSleepattack, 182, :npc_sleepattack, :neutral, :sc_sleep},
    {NpcBleeding, 660, :npc_bleeding, :neutral, :sc_bleeding}
  ]

  defp caster, do: %PlayerState{character_id: @caster_id}

  defp known_status_ids, do: Effects.all() |> Enum.map(& &1.id()) |> MapSet.new()

  for {module, id, _name, element, status} <- @family do
    describe "#{inspect(module)}" do
      test "its status atom has a registered effect module" do
        assert unquote(status) in known_status_ids()
      end

      test "cast/4 requests a survival notice that applies its status" do
        {:ok, definition} = Catalog.by_id(unquote(id))
        caster = caster()
        payload = {@target_id, 3, definition, unquote(status)}

        expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
          assert opts[:element] == unquote(element)
          assert opts[:skill_ratio] == 100
          assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
          :ok
        end)

        stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

        expect(StatusInterpreter, :apply_status, fn :mob, @target_id, unquote(status), opts ->
          assert opts[:caster_id] == @caster_id
          :ok
        end)

        assert {:ok, ^caster} =
                 unquote(module).cast(caster, {:unit, @target_id}, 3, definition)

        assert :ok = StatusStrike.deferred(payload, caster)
      end

      test "cast/4 applies no status before the survival notice" do
        {:ok, definition} = Catalog.by_id(unquote(id))
        caster = caster()
        payload = {@target_id, 3, definition, unquote(status)}

        expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
          assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
          :ok
        end)

        reject(&StatusInterpreter.apply_status/4)

        assert {:ok, ^caster} =
                 unquote(module).cast(caster, {:unit, @target_id}, 3, definition)
      end
    end
  end
end
