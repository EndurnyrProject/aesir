defmodule Aesir.ZoneServer.MechanicsSupervisor do
  use Supervisor

  alias Aesir.Commons.Application, as: CommonsApplication
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Homunculus.Catalogs, as: HomunculusCatalogs
  alias Aesir.ZoneServer.Mmo.ItemDrop.LevelPenalty
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups
  alias Aesir.ZoneServer.Mmo.ItemManagement.ScriptCompiler
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.MobSkill.Db, as: MobSkillDb
  alias Aesir.ZoneServer.Mmo.PetManagement.Catalog, as: PetCatalog
  alias Aesir.ZoneServer.Mmo.Refine.RefineDatabase
  alias Aesir.ZoneServer.Mmo.StatusEffect.CalcFlags
  alias Aesir.ZoneServer.Mmo.StatusEffect.DurationLookup
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleVerifier
  alias Aesir.ZoneServer.Npc.QuestInfo, as: NpcQuestInfo
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Shops
  alias Aesir.ZoneServer.Npc.ShopVerifier
  alias Aesir.ZoneServer.Npc.Verifier, as: NpcVerifier
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Placement

  def init([]) do
    if CommonsApplication.env() != :test, do: :ok = Mechanics.resolve!()

    :ok = MapCache.init()
    :ok = Interpreter.init()
    :ok = CalcFlags.reload()
    :ok = DurationLookup.reload()
    :ok = ItemGroups.reload()
    :ok = ScriptCompiler.compile_all!()
    :ok = NpcVerifier.verify!(NpcRegistry.reload().entries)
    :ok = NpcQuestInfo.reload()
    # Every NPC, warps included, is loaded here, before `Map.MapManager` starts
    # the map units and runs `OnInit`: its scripts look warps up, and an
    # unwarmed cache makes each of them load the files.
    :ok = Warps.reload()
    :ok = Shops.reload()
    :ok = MobSkillDb.reload()
    :ok = LevelPenalty.reload()
    :ok = RefineDatabase.reload()
    :ok = HomunculusCatalogs.reload()
    :ok = PetCatalog.reload()
    :ok = ShopVerifier.verify!(Shops.all())

    # WoE boot: reload the castle catalog and its static mapflags, then fail
    # loudly if any castle emperium/respawn cell is unwalkable (a bad coordinate
    # would otherwise surface only as a failed Emperium summon at AgitStart).
    # The runtime state of a castle, like the pending boss respawns of a map
    # and its NPCs' `OnInit`, is built when the map's unit starts
    # (`Map.Unit.Contents`).
    :ok = CastleDb.reload()
    :ok = load_placement()
    :ok = Placement.validate!()
    :ok = MapFlags.reload()
    :ok = CastleVerifier.verify!()

    # Switched on after the checks above, which read maps before any runs.
    :ok = Owner.set_guard(Application.get_env(:zone_server, :locality_guard, false))

    # `Map.MapManager` is last: it starts the map units at once, and they need
    # every process above, the WoE server listening for them included.
    children =
      [Aesir.ZoneServer.Map.PartitionedSupervisor, Aesir.ZoneServer.Npc.Relocation.LocalWriter] ++
        fame_board_children() ++
        [
          Aesir.ZoneServer.Unit.Player.PlayerSupervisor,
          Aesir.ZoneServer.Mmo.StatusTickManager,
          Aesir.ZoneServer.Mmo.Skill.Unit.Manager
        ] ++
        world_children()

    Supervisor.init(children, strategy: :one_for_one)
  end

  def start_link(init_arg) do
    Supervisor.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  # Tests own their maps and schedulers. Leave cached maps unplaced so
  # Owner.serves?/1 accepts fixtures without a node-wide map unit.
  if Mix.env() == :test do
    defp load_placement, do: Placement.reload(maps: [])
    defp world_children, do: []
  else
    defp load_placement, do: Placement.reload()

    defp world_children do
      [
        Aesir.ZoneServer.Mmo.Woe.Server,
        Aesir.ZoneServer.Npc.ClockScheduler,
        Aesir.ZoneServer.Map.MapManager
      ]
    end
  end

  # Tests start boards under a shared sandbox and claim their named tables.
  # In production the boards load before the first player rank checks.
  if Mix.env() == :test do
    defp fame_board_children, do: []
  else
    defp fame_board_children do
      [Aesir.ZoneServer.Mmo.Fame.TaekwonBoard, Aesir.ZoneServer.Mmo.Fame.AlchemistBoard]
    end
  end
end
