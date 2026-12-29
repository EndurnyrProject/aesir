defmodule Aesir.ZoneServer.Mmo.Skill.PortalAccessImportTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Aesir.Import.PortalAccess

  @tag :tmp_dir
  test "follows only the selected mode graph and resolves inherited warp permission", %{
    tmp_dir: root
  } do
    for dir <- ["npc/re", "npc/pre-re", "db/re", "db/pre-re", "conf"] do
      File.mkdir_p!(Path.join(root, dir))
    end

    File.write!(Path.join(root, "npc/re/scripts_main.conf"), "import: npc/re/maps.conf\n")

    File.write!(
      Path.join(root, "npc/re/maps.conf"),
      "//npc: npc/disabled.txt\nnpc: npc/shared.txt\nnpc: npc/re/maps.txt\n"
    )

    File.write!(Path.join(root, "npc/pre-re/scripts_main.conf"), "npc: npc/shared.txt\n")
    File.write!(Path.join(root, "npc/shared.txt"), "prontera\tmapflag\tnomemo\n")

    File.write!(
      Path.join(root, "npc/re/maps.txt"),
      "prontera\tmapflag\tnomemo\toff\nizlude\tmapflag\trestricted\t8\n"
    )

    File.write!(Path.join(root, "db/re/job_noenter_map.txt"), "JOB_RUNE_KNIGHT,4112,100\n")
    File.write!(Path.join(root, "db/pre-re/job_noenter_map.txt"), "// no job restrictions\n")

    File.write!(Path.join(root, "conf/groups.yml"), """
    Body:
      - Id: 0
        Name: Player
      - Id: 3
        Name: Parent
        Permissions:
          any_warp: true
          can_trade: true
      - Id: 4
        Name: Child
        Level: 1
        Inherit:
          Parent: true
        Permissions:
          can_trade: false
          can_trade_bounded: true
      - Id: 5
        Name: Refused
        Inherit:
          Parent: true
        Permissions:
          any_warp: false
      - Id: 6
        Name: Unconditional
        Permissions:
          trade_unconditional: true
      - Id: 7
        Name: All
        Permissions:
          all_permission: true
      - Id: 8
        Name: DeniedAfterAll
        Permissions:
          all_permission: true
          can_trade: false
          can_trade_bounded: false
          trade_unconditional: false
      - Id: 9
        Name: GrantedAfterDenial
        Permissions:
          can_trade: false
          can_trade_bounded: false
          trade_unconditional: false
          all_permission: true
    """)

    renewal = PortalAccess.build(root, :renewal)
    classic = PortalAccess.build(root, :pre_renewal)
    assert renewal["maps"]["prontera"] == %{"nomemo" => false}
    assert renewal["maps"]["izlude"] == %{"zone" => 4096}
    assert classic["maps"] == %{"prontera" => %{"nomemo" => true}}
    assert classic["jobs"] == %{}
    assert renewal["jobs"]["4054"] == %{"zone" => 4112, "group_level" => 100}

    assert renewal["groups"]["4"] == %{
             "name" => "Child",
             "log_commands" => false,
             "all_commands" => false,
             "commands" => [],
             "char_commands" => [],
             "any_warp" => true,
             "level" => 1,
             "can_trade" => true,
             "can_trade_bounded" => true,
             "trade_unconditional" => false,
             "disable_pvm" => false,
             "disable_pvp" => false
           }

    assert renewal["groups"]["5"]["any_warp"] == true
    assert renewal["groups"]["6"]["trade_unconditional"] == true
    assert renewal["groups"]["6"]["can_trade"] == false
    assert renewal["groups"]["7"]["any_warp"] == true
    assert renewal["groups"]["7"]["can_trade"] == true
    assert renewal["groups"]["7"]["can_trade_bounded"] == true
    assert renewal["groups"]["7"]["trade_unconditional"] == true

    for permission <- ["can_trade", "can_trade_bounded", "trade_unconditional"] do
      assert renewal["groups"]["8"][permission] == false
      assert renewal["groups"]["9"][permission] == true
    end
  end

  @tag :tmp_dir
  test "local removals precede inherited grants", %{tmp_dir: root} do
    File.mkdir_p!(Path.join(root, "conf"))

    File.write!(Path.join(root, "conf/extra.yml"), """
    Body:
      - Id: 2
        Commands: {warp: false, item: false, battleignore: true}
    """)

    groups =
      import_groups(root, """
      Body:
        - Id: 0
          Name: Player
          Commands: {showdelay: false, item: true}
        - Id: 10
          Name: Helper
          CharCommands: {zeny: true}
          LogCommands: true
        - Id: 2
          Name: Child
          Inherit: {PLAYER: true, Helper: true}
          Commands: {mapmove: true, item: true, killmonster2: true}
      Footer:
        Imports: [{Path: conf/extra.yml}]
      """)

    assert groups["2"]["commands"] == ~w(item jailtime killmonster2 monsterignore)
    assert groups["2"]["char_commands"] == ["zeny"]
    refute groups["2"]["log_commands"]
  end

  @tag :tmp_dir
  test "invalid grant flags and ambiguous inheritance fail import", %{tmp_dir: root} do
    for {row, error} <- [
          {"Commands: {item: maybe}", ~r/boolean/},
          {"LogCommands: maybe", ~r/boolean/},
          {"Inherit: {Ghost: true}", ~r/Ghost/i},
          {"Inherit: {Child: true}", ~r/cycle/},
          {"Level: 1\n  - {Id: 2, Name: child}", ~r/ambiguous/}
        ] do
      assert_raise ArgumentError, error, fn ->
        import_groups(root, "Body:\n  - Id: 1\n    Name: Child\n    #{row}\n")
      end
    end
  end

  defp import_groups(root, yaml) do
    for dir <- ["npc/re", "db/re", "conf"], do: File.mkdir_p!(Path.join(root, dir))
    File.write!(Path.join(root, "npc/re/scripts_main.conf"), "")
    File.write!(Path.join(root, "db/re/job_noenter_map.txt"), "")
    File.write!(Path.join(root, "conf/groups.yml"), yaml)
    PortalAccess.build(root, :renewal)["groups"]
  end

  @tag :tmp_dir
  test "imports direct, inherited and all-permission combat bans", %{tmp_dir: root} do
    for dir <- ["npc/re", "db/re", "conf"] do
      File.mkdir_p!(Path.join(root, dir))
    end

    File.write!(Path.join(root, "npc/re/scripts_main.conf"), "")
    File.write!(Path.join(root, "db/re/job_noenter_map.txt"), "")

    File.write!(Path.join(root, "conf/groups.yml"), """
    Body:
      - Id: 1
        Name: NoMonsterCombat
        Permissions:
          disable_pvm: true
      - Id: 2
        Name: NoPlayerCombat
        Permissions:
          disable_pvp: true
      - Id: 3
        Name: Inherited
        Inherit:
          NoPlayerCombat: true
      - Id: 4
        Name: All
        Permissions:
          all_permission: true
    """)

    groups = PortalAccess.build(root, :renewal)["groups"]

    assert %{"disable_pvm" => true, "disable_pvp" => false} = groups["1"]
    assert %{"disable_pvm" => false, "disable_pvp" => true} = groups["3"]
    assert %{"disable_pvm" => true, "disable_pvp" => true} = groups["4"]
  end
end
