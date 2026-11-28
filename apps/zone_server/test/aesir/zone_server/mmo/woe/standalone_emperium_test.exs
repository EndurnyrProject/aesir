defmodule Aesir.ZoneServer.Mmo.Woe.StandaloneEmperiumTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Factory
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb

  @hit %{
    basic_attack?: true,
    dmg_type: :physical,
    element: :neutral,
    infinite_defense: :emperium,
    is_short: true
  }

  setup do
    :error = CastleDb.by_map("prontera")
    :ok = MapFlags.set_runtime("prontera", :gvg_te, true)
    %{emperium: start_mob_session(mob_id: 1288, position: {151, 150}, hp: 100)}
  end

  test "a guilded player's normal hit lands without Guild Approval", %{emperium: emperium} do
    guild = Factory.insert(:guild)
    character = Factory.insert(:character, guild_id: guild.id)
    player = start_player_session(character: character, position: {150, 150})

    assert :ok =
             DamageApplication.apply_unit_damage(
               :mob,
               emperium.pid,
               emperium.unit_id,
               1,
               @hit,
               {:player, player.character.id}
             )

    assert get_mob_state(emperium.pid).hp == 99
  end

  test "an unguilded player's normal hit is refused", %{emperium: emperium} do
    player = start_player_session(position: {150, 150})

    assert {:error, :guild_required} =
             DamageApplication.apply_unit_damage(
               :mob,
               emperium.pid,
               emperium.unit_id,
               1,
               @hit,
               {:player, player.character.id}
             )

    assert get_mob_state(emperium.pid).hp == 100
  end
end
