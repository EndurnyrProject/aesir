defmodule Aesir.ZoneServer.Mmo.JobManagement.JobChangeTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Mmo.JobManagement.JobChange

  test "valid job id sends {:change_job, id} to the player's session and returns :ok" do
    char_id = System.unique_integer([:positive])
    DirectoryHelpers.receive_as(char_id)

    assert :ok = JobChange.request(char_id, 7)
    assert_receive {:progression, {:change_job, 7}}
  end

  test "unknown job id returns an error and sends nothing" do
    char_id = System.unique_integer([:positive])
    DirectoryHelpers.receive_as(char_id)

    assert {:error, :unknown_job} = JobChange.request(char_id, 99_999)
    refute_receive {:progression, {:change_job, _}}
  end
end
