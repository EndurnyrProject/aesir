defmodule Aesir.ZoneServer.Integration.MobCastSensorIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.ZoneServer.TestSupport.ClownSessions

  @fire_bolt 19

  test "a monster unable to cast senses the player before the first hit" do
    ClownSessions.blank_map("prontera")

    mob =
      start_mob_session(position: {151, 150}, modes: [:can_attack, :no_cast, :cast_sensor_idle])

    caster =
      :novice
      |> ClownSessions.character("prontera", {150, 150}, %{@fire_bolt => 10})
      |> ClownSessions.start_session()

    ClownSessions.cast(caster, @fire_bolt, 10, mob.unit_id)

    assert_eventually(fn ->
      state = get_mob_state(mob.pid)
      state.target_ref == {:player, caster.character.id} and state.hp == mob.mob_state.hp
    end)
  end
end
