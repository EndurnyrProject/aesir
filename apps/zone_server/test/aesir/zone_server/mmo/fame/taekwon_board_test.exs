defmodule Aesir.ZoneServer.Mmo.Fame.TaekwonBoardTest do
  # Sync: the board is a named process with a named table that reads the
  # database from its own process through the shared sandbox.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import Aesir.TestWait
  import ExUnit.CaptureLog

  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Phoenix.PubSub

  setup :set_mimic_from_context

  test "the board loads the positive TaeKwon and Baby TaeKwon scores when it starts" do
    taekwon = character(:taekwon, 5)
    baby = character(:baby_taekwon, 1)
    others = [character(:taekwon, 0), character(:star_gladiator, 9), character(:blacksmith, 9)]

    start_supervised!(TaekwonBoard)

    assert TaekwonBoard.member?(taekwon.id)
    assert TaekwonBoard.member?(baby.id)
    refute Enum.any?(others, &TaekwonBoard.member?(&1.id))
  end

  test "an invalidation rereads committed rows and leaves the ranked players alone" do
    entrant = character(:taekwon, 0)
    leaver = character(:taekwon, 3)
    start_supervised!(TaekwonBoard)
    refute TaekwonBoard.member?(entrant.id)
    :ok = PubSub.subscribe(Aesir.PubSub, "player:#{leaver.id}")

    :ok = Store.persist(entrant.id, 2)
    Repo.update!(Ecto.Changeset.change(leaver, class: job_id(:star_gladiator)))
    assert TaekwonBoard.invalidate() == :ok

    assert_eventually(fn ->
      TaekwonBoard.member?(entrant.id) and not TaekwonBoard.member?(leaver.id)
    end)

    refute_received _player_event
  end

  test "a failed reread keeps the last board" do
    ranked = character(:taekwon, 3)
    board = start_supervised!(TaekwonBoard)
    stub(Store, :ranking, fn :taekwon -> {:error, :unavailable} end)

    log =
      capture_log(fn ->
        TaekwonBoard.invalidate()
        :sys.get_state(board)
      end)

    assert log =~ "unavailable"
    assert TaekwonBoard.member?(ranked.id)
  end

  test "a job change rereads the board only when it can change it" do
    ranked = character(:taekwon, 3)
    famous = character(:star_gladiator, 4)
    unknown = character(:novice, 0)
    board = start_supervised!(TaekwonBoard)
    test = self()

    stub(Store, :ranking, fn :taekwon ->
      send(test, :reread)
      Mimic.call_original(Store, :ranking, [:taekwon])
    end)

    [taekwon, star_gladiator, novice] = Enum.map([:taekwon, :star_gladiator, :novice], &job_id/1)

    rereads? = fn change ->
      assert change.() == :ok
      :sys.get_state(board)

      receive do
        :reread -> true
      after
        0 -> false
      end
    end

    assert rereads?.(fn -> TaekwonBoard.job_changed(ranked.id, taekwon, star_gladiator, 3) end)
    assert rereads?.(fn -> TaekwonBoard.job_changed(famous.id, star_gladiator, taekwon, 4) end)
    refute rereads?.(fn -> TaekwonBoard.job_changed(famous.id, taekwon, star_gladiator, 4) end)
    refute rereads?.(fn -> TaekwonBoard.job_changed(unknown.id, novice, taekwon, 0) end)
  end

  test "no board reads as no member" do
    assert TaekwonBoard.member?(character(:taekwon, 3).id) == false
  end

  defp character(job, fame), do: insert(:character, class: job_id(job), fame: fame)

  defp job_id(job) do
    {:ok, id} = AvailableJobs.job_name_to_id(job)
    id
  end
end
