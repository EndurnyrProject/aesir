defmodule Aesir.ZoneServer.Integration.NinjaMovementTailIntegrationTest do
  @moduledoc """
  Shadow Leap through a live session: the hidden lander runs the landing
  cell's NPC touch while still hidden, and the cell's warp, which ignores
  hidden players, fires only once the leap's Hiding ends.
  """

  use Aesir.ZoneServer.IntegrationCase

  import Mimic

  alias Aesir.Net.GroundSkillCast
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @moduletag :capture_log

  @char_id 34_529

  defmodule LandingToucherNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [
        %{map: "prontera", x: 154, y: 152, sprite: 58, name: "LandingToucher", trigger: {2, 2}}
      ]

    alias Aesir.ZoneServer.Mmo.StatusStorage

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnTouch", ctx) do
      send(:ninja_tail_probe, {:touched, StatusStorage.has_status?(:player, 34_529, :sc_hiding)})
      ctx
    end
  end

  # The session must see the warp stub; this file is sync.
  setup :set_mimic_global

  setup do
    Aesir.TestProbe.register!(:ninja_tail_probe)
    NpcRegistry.reload([LandingToucherNpc])
    on_exit(fn -> :persistent_term.erase(NpcRegistry) end)

    warp =
      struct!(Warp,
        id: "shadow_leap_landing",
        map: "prontera",
        to_map: "prontera",
        x: 154,
        y: 150,
        to_x: 160,
        to_y: 160,
        trigger_on_hidden: false
      )

    stub(Warps, :for_map, fn
      "prontera" -> {:ok, [warp]}
      _map -> :error
    end)

    :ok
  end

  test "the landing touch runs while hidden and the warp only after Hiding ends" do
    for {x, y} <- [{150, 150}, {154, 150}, {160, 160}],
        do: assert(Cell.traversable?("prontera", x, y))

    character =
      Aesir.Factory.build(:character,
        id: @char_id,
        class: 25,
        sp: 100,
        max_sp: 100,
        learned_skills: %{529 => 1}
      )

    ninja = start_player_session(character: character, map_name: "prontera", position: {150, 150})
    on_exit(fn -> end_player_session(ninja) end)

    :ok = StatusInterpreter.apply_status(:player, @char_id, :sc_hiding, duration: 60_000)
    assert StatusStorage.has_status?(:player, @char_id, :sc_hiding)

    PlayerSession.deliver_message(ninja.pid, %GroundSkillCast{
      skill_id: 529,
      level: 1,
      x: 154,
      y: 150
    })

    assert_receive {:touched, true}, 4_000
    assert_eventually(fn -> match?(%{x: 160, y: 160}, get_player_state(ninja.pid)) end)
    refute StatusStorage.has_status?(:player, @char_id, :sc_hiding)
  end
end
