defmodule Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandlerTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.Net.HomunculusAttackCommand
  alias Aesir.Net.HomunculusCastSkillCommand
  alias Aesir.Net.HomunculusMoveCommand
  alias Aesir.Net.HomunculusRequest
  alias Aesir.Net.HomunculusResult
  alias Aesir.Net.SystemNotice
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  test "the owner's skill block refuses homunculus casts but allows attack and move" do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    owner = build(:player_state, action_blocks: 0x004, walk_speed: PlayerState.base_walk_speed())

    companion =
      build(:homunculus_state,
        owner_character_id: owner.character_id,
        owner_session_pid: self(),
        lifecycle: :active,
        world_gid: 3_000_001,
        map_name: owner.map_name,
        x: owner.x,
        y: owner.y,
        hp: 100,
        max_hp: 100,
        sp: 100,
        max_sp: 100,
        learned_skills: %{8_002 => 1}
      )

    session = build(:session_state, game_state: owner, homunculus: companion)

    request = %HomunculusRequest{
      request_id: 1,
      command:
        {:cast_skill,
         %HomunculusCastSkillCommand{skill_id: 8_002, level: 1, target: {:self, true}}}
    }

    assert {:noreply, updated} = CommandHandler.request(request, session)
    assert_received {:send, _, {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}

    assert_received {:send, _,
                     {:homunculus_result,
                      %HomunculusResult{
                        request_id: 1,
                        success: false,
                        error: :HOMUNCULUS_ERROR_BUSY
                      }}}

    assert updated.homunculus.casting == nil
    assert updated.homunculus_runtime.cast_timer_ref == nil
    assert updated.homunculus.sp == companion.sp

    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        x: owner.x,
        y: owner.y + 1
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())

    attack = %HomunculusRequest{
      request_id: 2,
      command: {:attack, %HomunculusAttackCommand{target_id: mob.instance_id}}
    }

    assert {:noreply, attacked} = CommandHandler.request(attack, updated)

    assert_received {:send, _,
                     {:homunculus_result, %HomunculusResult{request_id: 2, success: true}}}

    move = %HomunculusRequest{
      request_id: 3,
      command: {:move, %HomunculusMoveCommand{x: owner.x + 1, y: owner.y}}
    }

    assert {:noreply, moved} = CommandHandler.request(move, attacked)

    assert_received {:send, _,
                     {:homunculus_result, %HomunculusResult{request_id: 3, success: true}}}

    assert moved.homunculus.movement_state == :moving
    refute_received {:send, _, {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}
  end

  test "a skill-blocked owner without a companion is refused as busy" do
    owner = build(:player_state, action_blocks: 0x004)
    session = build(:session_state, game_state: owner, homunculus: nil)

    request = %HomunculusRequest{
      request_id: 4,
      command:
        {:cast_skill,
         %HomunculusCastSkillCommand{skill_id: 8_002, level: 1, target: {:self, true}}}
    }

    assert {:noreply, _session} = CommandHandler.request(request, session)
    assert_received {:send, _, {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}

    assert_received {:send, _,
                     {:homunculus_result,
                      %HomunculusResult{
                        request_id: 4,
                        success: false,
                        error: :HOMUNCULUS_ERROR_BUSY
                      }}}
  end

  test "clear_companion_runtime cancels and clears every transient ref and stale event" do
    refs = for _field <- 1..9, do: :erlang.start_timer(60_000, self(), :stale)

    [active, cooldown, hunger, checkpoint, ai, movement, separation, cast, explosion] = refs

    runtime = %Runtime{
      active_expiry_timer_ref: active,
      active_deadline_ms: 1,
      clocks_online: true,
      cooldown_timer_ref: cooldown,
      hunger_timer_ref: hunger,
      checkpoint_timer_ref: checkpoint,
      ai_timer_ref: ai,
      movement_timer_ref: movement,
      separation_timer_ref: separation,
      cast_timer_ref: cast,
      bio_explosion_timer_ref: explosion,
      bio_explosion_descriptor: %{token: make_ref()},
      movement_path: [{1, 1}],
      last_basic_attack_at_ms: 1,
      hp_regen_deadline_ms: 1,
      sp_regen_deadline_ms: 1,
      private_dirty: true
    }

    session = %SessionState{
      connection_pid: self(),
      game_state: %PlayerState{},
      homunculus_runtime: runtime
    }

    cleared = CommandHandler.clear_companion_runtime(session)
    assert cleared.homunculus_runtime == %Runtime{private_dirty: false}
    assert Enum.all?(refs, &(&1 |> :erlang.read_timer() == false))

    events = [
      {:active_expired, active},
      {:cooldowns_expired, cooldown},
      {:hunger_tick, hunger},
      {:checkpoint, checkpoint},
      {:ai_tick, ai},
      {:movement_tick, movement},
      {:separation_timeout, separation},
      {{:cast_complete, make_ref()}, cast},
      {:bio_explosion, explosion}
    ]

    Enum.each(events, fn {event, ref} ->
      assert {:noreply, ^cleared} = CommandHandler.info(event, ref, cleared)
    end)

    refute_receive {:timeout, _ref, :stale}
  end
end
