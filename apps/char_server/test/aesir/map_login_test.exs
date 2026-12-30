defmodule Aesir.CharServer.MapLoginTest do
  use Aesir.DataCase, async: true
  use Mimic

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.CharServer
  alias Aesir.CharServer.Characters
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.InterServer.Schemas.ServerStatus
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.SelectChar
  alias Aesir.Net.ZoneServerInfo

  setup do
    cluster_id = "map-login-#{System.unique_integer([:positive])}"

    stub(Application, :fetch_env!, fn
      :char_server, :server_info -> [cluster_id: cluster_id]
      app, key -> Mimic.call_original(Application, :fetch_env!, [app, key])
    end)

    character = insert(:character, last_map: "izlude", last_x: 44, last_y: 55)
    session = %{account_id: character.account_id, authenticated: true}

    %{character: character, cluster_id: cluster_id, session: session}
  end

  test "selects the map owner rather than another online zone", context do
    %{character: character, cluster_id: cluster_id, session: session} = context
    char_id = character.id

    register_map(cluster_id, character.last_map, :owner@host)
    register_zone(cluster_id, :other@host, 5120)
    register_zone(cluster_id <> "-other", :owner@host, 5121)
    register_zone(cluster_id, :owner@host, 5122)

    stub(SessionManager, :issue_zone_token, fn _, ^char_id -> {:ok, "token"} end)

    assert {:ok, %{last_map: "izlude"},
            [
              {:zone_server_info,
               %ZoneServerInfo{char_id: ^char_id, map_name: "izlude", port: 5122}}
            ]} =
             CharServer.handle_message(%SelectChar{slot: 0}, :control, session)
  end

  @tag :capture_log
  test "refuses when only another node or another cluster is online", context do
    %{character: character, cluster_id: cluster_id, session: session} = context

    register_map(cluster_id, character.last_map, :owner@host)
    register_zone(cluster_id, :other@host, 5120)
    register_zone(cluster_id <> "-other", :owner@host, 5121)
    reject(&SessionManager.issue_zone_token/2)

    assert {:ok, ^session} = CharServer.handle_message(%SelectChar{slot: 0}, :control, session)
  end

  test "persists the first available city before issuing the token", context do
    %{character: character, cluster_id: cluster_id, session: session} = context
    char_id = character.id

    register_map(cluster_id, "prontera", :booting@host)
    register_zone(cluster_id, :booting@host, 5123, :booting)
    register_map(cluster_id, "payon", :owner@host)
    register_map(cluster_id, "geffen", :other@host)
    register_zone(cluster_id, :owner@host, 5122)
    register_zone(cluster_id, :other@host, 5120)

    stub(SessionManager, :issue_zone_token, fn _, ^char_id ->
      assert {:ok, %{last_map: "payon", last_x: 162, last_y: 58}} =
               Characters.get_character(char_id)

      {:ok, "token"}
    end)

    assert {:ok, %{last_map: "payon", last_position: {162, 58}},
            [{:zone_server_info, %ZoneServerInfo{map_name: "payon", port: 5122}}]} =
             CharServer.handle_message(%SelectChar{slot: 0}, :control, session)
  end

  @tag game_mode: :renewal
  test "accepts Mora as a last resort in renewal", context do
    %{character: character, cluster_id: cluster_id, session: session} = context
    char_id = character.id

    register_map(cluster_id, "mora", :owner@host)
    register_zone(cluster_id, :owner@host, 5122)
    stub(SessionManager, :issue_zone_token, fn _, ^char_id -> {:ok, "token"} end)

    assert {:ok, %{last_position: {57, 143}},
            [{:zone_server_info, %ZoneServerInfo{map_name: "mora", port: 5122}}]} =
             CharServer.handle_message(%SelectChar{slot: 0}, :control, session)
  end

  @tag :capture_log
  @tag game_mode: :pre_renewal
  test "refuses Mora as a fallback in pre-renewal", %{cluster_id: cluster_id, session: session} do
    register_map(cluster_id, "mora", :owner@host)
    register_zone(cluster_id, :owner@host, 5122)
    reject(&SessionManager.issue_zone_token/2)

    assert {:ok, ^session} = CharServer.handle_message(%SelectChar{slot: 0}, :control, session)
  end

  @tag :capture_log
  test "does not issue a token if the fallback point cannot be saved", context do
    %{character: character, cluster_id: cluster_id, session: session} = context

    register_map(cluster_id, "prontera", :owner@host)
    register_zone(cluster_id, :owner@host, 5122)
    Repo.delete!(character)
    stub(Characters, :select_character, fn _, 0 -> {:ok, character} end)
    reject(&SessionManager.issue_zone_token/2)

    assert {:ok, ^session} = CharServer.handle_message(%SelectChar{slot: 0}, :control, session)
  end

  defp register_map(cluster_id, map, owner) do
    start_supervised!({Entry, key: {:map, cluster_id, map}, value: %{node: owner, zone: "test"}},
      id: {:map, cluster_id, map}
    )
  end

  defp register_zone(cluster_id, owner, port, status \\ :online) do
    id = "#{cluster_id}-#{port}"

    zone =
      ServerStatus.new(
        id,
        :zone_server,
        {127, 0, 0, 1},
        port,
        1000,
        %{cluster_id: cluster_id},
        status
      )

    start_supervised!({Entry, key: {:server, id}, value: %{zone | server_node: owner}},
      id: {:server, id}
    )
  end
end
