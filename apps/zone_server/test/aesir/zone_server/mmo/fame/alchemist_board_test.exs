defmodule Aesir.ZoneServer.Mmo.Fame.AlchemistBoardTest do
  use Aesir.DataCase, async: false

  import Aesir.Factory

  alias Aesir.ZoneServer.Mmo.Fame
  alias Aesir.ZoneServer.Mmo.Fame.AlchemistBoard
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Unit.Player.Handlers.FameHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState

  test "the board loads the ten highest positive Alchemist scores, including offline Creators" do
    creator = character(:creator, 100)
    for score <- 2..10, do: character(:alchemist, score)
    eleventh = character(:alchemist, 1)
    zero = character(:alchemist, 0)
    blacksmith = character(:blacksmith, 101)

    start_supervised!(AlchemistBoard)

    assert AlchemistBoard.member?(creator.id)
    refute AlchemistBoard.member?(eleventh.id)
    refute AlchemistBoard.member?(zero.id)
    refute AlchemistBoard.member?(blacksmith.id)
  end

  test "a ranked Creator is not a member while no board is running" do
    refute AlchemistBoard.member?(character(:creator, 100).id)
  end

  test "an award that ties the cutoff refreshes only the Alchemist board" do
    for score <- 11..19, do: character(:alchemist, score)
    tenth = character(:alchemist, 10)
    entrant = character(:alchemist, 9)
    alchemist_board = start_supervised!(AlchemistBoard)
    taekwon_board = start_supervised!(TaekwonBoard)
    taekwon = character(:taekwon, 5)

    assert AlchemistBoard.member?(tenth.id)
    refute AlchemistBoard.member?(entrant.id)

    player = entrant |> PlayerState.new() |> Fame.award(1)
    assert FameHandler.drain(nil, player).pending_fame_awards == []
    :sys.get_state(alchemist_board)
    :sys.get_state(taekwon_board)

    assert AlchemistBoard.member?(entrant.id)
    refute AlchemistBoard.member?(tenth.id)
    refute TaekwonBoard.member?(taekwon.id)
  end

  test "a job change away from Alchemist refreshes only the Alchemist board" do
    creator = character(:creator, 100)
    zero = character(:alchemist, 0)
    alchemist_board = start_supervised!(AlchemistBoard)
    taekwon_board = start_supervised!(TaekwonBoard)
    taekwon = character(:taekwon, 5)
    session = %SessionState{connection_pid: self(), game_state: PlayerState.new(creator)}

    assert AlchemistBoard.member?(creator.id)
    refute AlchemistBoard.member?(zero.id)
    assert {:ok, _session} = ProgressionHandler.apply_job_change(job_id(:merchant), session)
    :sys.get_state(alchemist_board)
    :sys.get_state(taekwon_board)

    refute AlchemistBoard.member?(creator.id)
    refute TaekwonBoard.member?(taekwon.id)
  end

  defp character(job, fame), do: insert(:character, class: job_id(job), fame: fame)

  defp job_id(job) do
    {:ok, id} = AvailableJobs.job_name_to_id(job)
    id
  end
end
