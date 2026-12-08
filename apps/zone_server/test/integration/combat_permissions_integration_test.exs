defmodule Aesir.ZoneServer.Integration.CombatPermissionsIntegrationTest do
  @moduledoc """
  End-to-end coverage of group combat bans and GM attack immunity through real
  sessions:

    * an account whose group grants `disable_pvm` logs in, its normal attack on
      a monster is refused while an unrestricted player's lands, and its
      published combat flags are gone after it logs out;
    * a level 99 GM toggles `@monsterignore` and `@battleignore` through the
      session's `GmCommand` handling, and an aggressive monster beside them
      ignores them until the immunity ends.

  The banned group comes from an import overlay over the shipped group table,
  read through a process-private database root.
  """

  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  import Aesir.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.ActionRequest
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.GmCommand
  alias Aesir.Net.Respawn
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.Db.Source
  alias Aesir.ZoneServer.DbTestSetup
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess

  @map "prontera"
  @banned_group 37
  @portal_access "portal_access.yml"

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    :ok
  end

  @tag :tmp_dir
  test "a disable_pvm account cannot attack a monster and its flags leave with it", %{
    tmp_dir: root
  } do
    grant_disable_pvm(root, @banned_group)

    banned = insert(:character, account: build(:account, group_id: @banned_group))
    control = insert(:character, account: build(:account, group_id: 0))

    banned_session = start_player_session(character: banned, map_name: @map, position: {150, 150})

    control_session =
      start_player_session(character: control, map_name: @map, position: {152, 150})

    Mimic.allow(HitCalculations, self(), control_session.pid)

    mob =
      start_mob_session(
        unit_id: control.id + 1,
        map_name: @map,
        position: {151, 150},
        hp: 100_000,
        max_hp: 100_000
      )

    assert UnitRegistry.combat_flags(banned.id) == MapSet.new([:pvm])

    simulate_incoming_message(banned_session.pid, %ActionRequest{
      target_id: mob.unit_id,
      action: 0
    })

    assert %{canlog_at: nil, game_state: %{action_state: :idle}} =
             PlayerSession.get_state(banned_session.pid)

    simulate_incoming_message(control_session.pid, %ActionRequest{
      target_id: mob.unit_id,
      action: 0
    })

    assert_eventually(fn -> get_mob_state(mob.pid).hp < 100_000 end)

    ref = Process.monitor(banned_session.pid)
    simulate_incoming_message(banned_session.pid, %Respawn{type: 1})

    assert_receive {:DOWN, ^ref, :process, _pid, :normal}, 1_000
    assert {:error, :not_found} = UnitRegistry.get_unit(:player, banned.id)
    assert UnitRegistry.combat_flags(banned.id) == MapSet.new()
  end

  test "an aggressive monster ignores a GM under @monsterignore until @battleignore" do
    gm = insert(:character, account: build(:account, gm_level: 99))
    player = start_player_session(character: gm, map_name: @map, position: {150, 150})
    player_ref = {:player, gm.id}

    simulate_incoming_message(player.pid, %GmCommand{command: "@monsterignore"})

    assert_receive {:packet_sent,
                    %ChatNotice{kind: :INFO, text: "You are now immune to attacks."}, _},
                   1_000

    mob =
      start_mob_session(
        map_name: @map,
        position: {151, 150},
        modes: [:aggressive, :can_attack],
        awake: true
      )

    Mimic.allow(HitCalculations, self(), mob.pid)
    hp_before = hp(player.pid)

    assert hard_think(mob, gm.id).target_ref == nil

    simulate_incoming_message(player.pid, %GmCommand{command: "@battleignore"})

    assert_receive {:packet_sent, %ChatNotice{kind: :INFO, text: "Returned to normal state."}, _},
                   1_000

    assert hard_think(mob, gm.id).target_ref == player_ref
    assert_eventually(fn -> hp(player.pid) < hp_before end)
  end

  # Copies the shipped group table under `root` and grants `disable_pvm` to
  # `group_id` through an import overlay, then reloads the group index from
  # that root. The index is global, so it is rebuilt from the shipped data
  # when the test exits.
  defp grant_disable_pvm(root, group_id) do
    [shipped | _overlays] = Source.sources(@portal_access)
    base = Path.join(root, Layout.rel_path(@portal_access, GameMode.mode()))
    overlay = Path.join(root, Layout.import_rel_path(@portal_access))

    File.mkdir_p!(Path.dirname(base))
    File.mkdir_p!(Path.dirname(overlay))
    File.cp!(shipped, base)
    File.write!(overlay, "groups:\n  '#{group_id}': {disable_pvm: true}\n")

    on_exit(&PortalAccess.reload/0)

    Task.async(fn ->
      :ok = DbTestSetup.stub_root(root)
      PortalAccess.reload()
    end)
    |> Task.await()
  end

  defp hard_think(mob, player_id) do
    MobSession.hard_think(mob.pid, player_id)
    get_mob_state(mob.pid)
  end

  defp hp(pid), do: get_player_state(pid).stats.current_state.hp
end
