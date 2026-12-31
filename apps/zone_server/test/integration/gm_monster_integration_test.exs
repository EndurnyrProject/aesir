defmodule Aesir.ZoneServer.Integration.GmMonsterIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Gm.Commands.Monster
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor

  test "named monsters are independent, attackable and have no respawn" do
    issuer =
      start_player_session(
        id: 6181,
        name: "Host",
        map_name: "prontera",
        position: {150, 150},
        connection_pid: self()
      )

    on_exit(fn -> end_player_session(issuer) end)
    old = MobSupervisor.get_mob_processes("prontera")

    assert :ok =
             Monster.execute(["poring", "2", "Guests"], %{
               game_state: get_player_state(issuer.pid),
               connection_pid: self()
             })

    assert_receive {:send, :world, {:chat_notice, %ChatNotice{text: "Spawned 2/2."}}}, 2000
    guests = MobSupervisor.get_mob_processes("prontera") -- old
    assert length(guests) == 2

    for guest <- guests do
      assert %{hp: hp, name: "Guests", respawn_delay: 0, master_id: nil} =
               MobSession.get_state(guest)

      MobSession.apply_damage(guest, 1, 6181)
      assert MobSession.get_state(guest).hp == hp - 1
    end
  end
end
