defmodule Aesir.ZoneServer.Integration.SoulLinkIntegrationTest do
  @moduledoc """
  A link one player's session puts on another: what the linked client is told and
  can do while it lasts, and what is left when its time runs out.
  """
  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillList
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @moduletag :capture_log

  @novice 0
  @blacksmith 10
  @bard 19
  @soul_linker 4049

  @hammer_fall 110
  @adrenaline_rush 111
  @poem_of_bragi 321
  @blacksmith_link 458
  @bard_link 455
  @advanced_adrenaline_rush 459

  @violin 1901
  @right_hand 2

  test "a Blacksmith link lends Advanced Adrenaline Rush to its holder's client until it ends" do
    linker = start_linker(@blacksmith_link)
    learned = %{"#{@hammer_fall}" => 2, "#{@adrenaline_rush}" => 5}
    smith = start_player(@blacksmith, {152, 150}, learned)
    smith_id = smith.character.id
    flush_packets()

    cast(linker, @blacksmith_link, 5, smith_id)
    assert next_skill_list()[@advanced_adrenaline_rush] == 1

    cast(smith, @advanced_adrenaline_rush, 1, smith_id)
    assert_eventually(fn -> has_status?(smith, :sc_adrenaline2) end)

    run_out(smith, :sc_spirit)
    refute Map.has_key?(next_skill_list(), @advanced_adrenaline_rush)
  end

  # A renewal song reaches its singer with or without the link.
  @tag game_mode: :pre_renewal, integration_re: false
  test "a Bard takes its own Poem of Bragi while linked, and nothing from a field sung afterwards" do
    linker = start_linker(@bard_link)
    bard = start_player(@bard, {152, 150}, %{"#{@poem_of_bragi}" => 10}, weapon: @violin)
    listener = start_player(@novice, {154, 150}, %{})
    bard_id = bard.character.id

    cast(linker, @bard_link, 5, bard_id)
    assert_eventually(fn -> SoulLink.held?({:player, bard_id}, :bard_dancer) end)

    cast(bard, @poem_of_bragi, 10, bard_id)
    assert_eventually(fn -> has_status?(bard, :sc_poembragi) end)

    run_out(bard, :sc_spirit)
    [field] = Storage.get_groups_by_caster(:player, bard_id)
    :ok = Manager.destroy(field.group_id)
    for player <- [bard, listener], do: run_out(player, :sc_poembragi)

    cast(bard, @poem_of_bragi, 10, bard_id)
    assert_eventually(fn -> has_status?(listener, :sc_poembragi) end)

    # The song reaches everyone on its cells within the singer's own cast.
    _cast_over = get_player_state(bard.pid)
    refute has_status?(bard, :sc_poembragi)
  end

  # The linker's client keeps its messages, so every message the test receives
  # went to the other players.
  defp start_linker(link) do
    silent = spawn_link(fn -> receive do: (:stop -> :ok) end)
    start_player(@soul_linker, {150, 150}, %{"#{link}" => 5}, connection_pid: silent)
  end

  defp start_player(class, position, learned_skills, opts \\ []) do
    {weapon, opts} = Keyword.pop(opts, :weapon)

    character =
      insert(:character,
        class: class,
        base_level: 99,
        job_level: 50,
        job_change_levels: %{"second" => 1},
        dex: 99,
        int: 50,
        hp: 1_000,
        sp: 500,
        learned_skills: Map.put(learned_skills, "1", 9)
      )

    if weapon,
      do: insert(:inventory_item, character: character, nameid: weapon, equip: @right_hand)

    start_player_session([character: character, map_name: "prontera", position: position] ++ opts)
  end

  defp cast(player, skill_id, level, target_id) do
    assert_eventually(fn ->
      PlayerState.act_ready?(get_player_state(player.pid), System.monotonic_time(:millisecond))
    end)

    simulate_incoming_message(player.pid, %SkillCast{
      skill_id: skill_id,
      level: level,
      target_id: target_id
    })
  end

  defp next_skill_list do
    assert_receive {:packet_sent, %SkillList{skills: skills}, _channel}, 4_000
    Map.new(skills, &{&1.skill_id, &1.level})
  end

  defp has_status?(player, status),
    do: StatusStorage.has_status?(:player, player.character.id, status)

  # Ends a status through the status clock, as its time running out does.
  defp run_out(player, status) do
    :ok =
      StatusStorage.update_status(:player, player.character.id, status, fn held ->
        %{held | expires_at: System.monotonic_time(:millisecond) - 1}
      end)

    StatusTickManager.force_tick()
    assert_eventually(fn -> not has_status?(player, status) end)
  end
end
