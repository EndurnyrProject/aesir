defmodule Aesir.ZoneServer.Script.DslMiscReadsTest do
  @moduledoc """
  Covers the mode/VIP/marriage/time reads (`checkre/2`, `vip_status/2`,
  `getpartnerid/1`, `gettimetick/2`), the progression reads `upper/1` and
  `skill_point/1`, and the client-packet effect ops
  (`cutin/3`, `soundeffect/3`) short-circuiting on a detached or errored ctx.
  """

  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory
  use Mimic

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.Member
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression

  setup :set_mimic_from_context
  setup :verify_on_exit!

  defp game_state(opts) do
    %PlayerState{
      character_id: 1,
      account_id: 100,
      partner_id: Keyword.get(opts, :partner_id, 0),
      cart_type: Keyword.get(opts, :cart_type, 0),
      party_id: Keyword.get(opts, :party_id, 0),
      guild_id: Keyword.get(opts, :guild_id, 0),
      stats: %Stats{
        progression: %PlayerProgression{
          job_id: Keyword.get(opts, :job_id, 0),
          skill_point: Keyword.get(opts, :skill_point, 0)
        }
      }
    }
  end

  defp ctx(opts \\ []) do
    build(:script_ctx, game_state: game_state(opts), session_pid: self())
  end

  describe "checkcart/1" do
    test "returns 1 when a cart is mounted, else 0" do
      assert Dsl.checkcart(ctx(cart_type: 1)) == 1
      assert Dsl.checkcart(ctx(cart_type: 3)) == 1
      assert Dsl.checkcart(ctx()) == 0
    end

    @tag :capture_log
    test "ends the script on a detached ctx" do
      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.checkcart(%{ctx() | game_state: nil}))
    end
  end

  describe "getcharid/2" do
    test "type 0 is the char id, 3 the account id" do
      assert Dsl.getcharid(ctx(), 0) == 1
      assert Dsl.getcharid(ctx(), 3) == 100
    end

    test "type 1 is the party id, 0 when partyless" do
      assert Dsl.getcharid(ctx(party_id: 77), 1) == 77
      assert Dsl.getcharid(ctx(), 1) == 0
    end

    test "type 2 is the guild id, 0 when guildless" do
      assert Dsl.getcharid(ctx(guild_id: 55), 2) == 55
      assert Dsl.getcharid(ctx(), 2) == 0
      assert Dsl.getcharid(ctx(guild_id: nil), 2) == 0
    end

    test "unknown types return 0" do
      assert Dsl.getcharid(ctx(), 9) == 0
    end

    @tag :capture_log
    test "ends the script on a detached ctx" do
      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.getcharid(%{ctx() | game_state: nil}, 0))
    end
  end

  describe "getguildname/2" do
    test "returns the guild name and works without an attached player" do
      expect(GuildManager, :get, fn 55 ->
        {:ok, %GuildState{guild_id: 55, name: "Knights", master_char_id: 1}}
      end)

      assert Dsl.getguildname(%{ctx() | game_state: nil}, 55) == "Knights"
    end

    test "returns null when the guild does not exist" do
      expect(GuildManager, :get, fn 999 -> {:error, :not_found} end)

      assert Dsl.getguildname(ctx(), 999) == "null"
    end
  end

  describe "getguildmaster/2" do
    test "returns the master's name when the guild is live and the master is a member" do
      expect(GuildManager, :get, fn 55 ->
        {:ok,
         %GuildState{
           guild_id: 55,
           name: "Knights",
           master_char_id: 1,
           members: %{1 => %Member{char_id: 1, name: "Arthur", base_level: 99, online: true}}
         }}
      end)

      assert Dsl.getguildmaster(%{ctx() | game_state: nil}, 55) == "Arthur"
    end

    test "returns an empty string when the guild does not exist" do
      expect(GuildManager, :get, fn 999 -> {:error, :not_found} end)

      assert Dsl.getguildmaster(ctx(), 999) == ""
    end

    test "returns an empty string when the master is not in the member map" do
      expect(GuildManager, :get, fn 55 ->
        {:ok, %GuildState{guild_id: 55, name: "Knights", master_char_id: 1, members: %{}}}
      end)

      assert Dsl.getguildmaster(ctx(), 55) == ""
    end
  end

  describe "checkre/2" do
    test "every renewal feature flag (0..5) is on in renewal and off in pre-renewal" do
      stub(GameMode, :mode, fn -> :renewal end)
      for type <- 0..5, do: assert(Dsl.checkre(ctx(), type) == 1)

      stub(GameMode, :mode, fn -> :pre_renewal end)
      for type <- 0..5, do: assert(Dsl.checkre(ctx(), type) == 0)
    end

    test "an unknown type returns 0 in both modes" do
      stub(GameMode, :mode, fn -> :renewal end)
      assert Dsl.checkre(ctx(), 6) == 0
      assert Dsl.checkre(ctx(), -1) == 0

      stub(GameMode, :mode, fn -> :pre_renewal end)
      assert Dsl.checkre(ctx(), 6) == 0
    end

    test "ignores the ctx (works detached)" do
      stub(GameMode, :mode, fn -> :renewal end)
      assert Dsl.checkre(%{ctx() | game_state: nil}, 0) == 1
    end
  end

  describe "upper/1" do
    test "is 1 for transcendent lineages, 2 for baby lineages, 0 otherwise" do
      for job_id <- [4001, 4002, 4008, 4060], do: assert(Dsl.upper(ctx(job_id: job_id)) == 1)
      for job_id <- [4023, 4024], do: assert(Dsl.upper(ctx(job_id: job_id)) == 2)
      for job_id <- [0, 7, 4054], do: assert(Dsl.upper(ctx(job_id: job_id)) == 0)
    end

    @tag :capture_log
    test "ends the script on a detached ctx" do
      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.upper(%{ctx() | game_state: nil}))
    end
  end

  describe "skill_point/1" do
    test "reads the unspent skill points" do
      assert Dsl.skill_point(ctx(skill_point: 9)) == 9
      assert Dsl.skill_point(ctx()) == 0
    end

    @tag :capture_log
    test "ends the script on a detached ctx" do
      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.skill_point(%{ctx() | game_state: nil}))
    end
  end

  describe "vip_status/2 (Aesir has no VIP tier)" do
    test "always returns 0 for every type" do
      for type <- 1..3, do: assert(Dsl.vip_status(ctx(), type) == 0)
    end

    test "ignores the ctx (works detached)" do
      assert Dsl.vip_status(%{ctx() | game_state: nil}, 1) == 0
    end
  end

  describe "gettimestr/3" do
    test "formats the server local time with the strftime pattern" do
      now = NaiveDateTime.local_now()

      assert Dsl.gettimestr(ctx(), "%H%M", 5) == Calendar.strftime(now, "%H%M")
      assert Dsl.gettimestr(ctx(), "%Y-%m-%d", 11) == Calendar.strftime(now, "%Y-%m-%d")
    end

    test "truncates to strftime's buffer size (maxlen - 1)" do
      now = NaiveDateTime.local_now()
      formatted = Calendar.strftime(now, "%Y-%m-%d")

      assert Dsl.gettimestr(ctx(), "%Y-%m-%d", 5) == String.slice(formatted, 0, 4)
      assert Dsl.gettimestr(ctx(), "%H%M", 1) == ""
      assert Dsl.gettimestr(ctx(), "%H%M", 0) == ""
    end

    test "works detached" do
      assert Dsl.gettimestr(%{ctx() | game_state: nil}, "%H%M", 5) =~ ~r/^\d{4}$/
    end
  end

  describe "gettimetick/2" do
    test "type 2 is the Unix epoch timestamp in seconds" do
      assert_in_delta Dsl.gettimetick(ctx(), 2), System.os_time(:second), 2
    end

    test "type 1 is the seconds elapsed since local midnight" do
      %NaiveDateTime{hour: hour, minute: minute, second: second} = NaiveDateTime.local_now()
      expected = hour * 3600 + minute * 60 + second

      tick = Dsl.gettimetick(ctx(), 1)

      assert tick in 0..86_399
      assert abs(tick - expected) <= 2 or abs(tick - expected) >= 86_397
    end

    test "type 0 (and unknown types) is a non-negative monotonic millisecond tick" do
      first = Dsl.gettimetick(ctx(), 0)
      second = Dsl.gettimetick(ctx(), 7)

      assert first >= 0
      assert second >= first
    end

    test "ignores the ctx (works detached)" do
      assert is_integer(Dsl.gettimetick(%{ctx() | game_state: nil}, 2))
    end
  end

  describe "gettime/2" do
    test "reads the local-time calendar components by DT_* type" do
      now = NaiveDateTime.local_now()

      assert Dsl.gettime(ctx(), 3) == now.hour
      assert Dsl.gettime(ctx(), 5) == now.day
      assert Dsl.gettime(ctx(), 6) == now.month
      assert Dsl.gettime(ctx(), 7) == now.year
    end

    test "day of week is 0=Sunday..6=Saturday (rAthena tm_wday)" do
      dow = Dsl.gettime(ctx(), 4)

      assert dow in 0..6
      assert dow == Date.day_of_week(NaiveDateTime.local_now(), :sunday) - 1
    end

    test "day of year is 0-based (Jan 1 is 0)" do
      doy = Dsl.gettime(ctx(), 8)

      assert doy in 0..365
      assert doy == Date.day_of_year(NaiveDateTime.local_now()) - 1
    end

    test "type 9 returns YYYYMMDD" do
      before = NaiveDateTime.local_now()
      value = Dsl.gettime(ctx(), 9)
      after_call = NaiveDateTime.local_now()

      assert value in [date_number(before), date_number(after_call)]
    end

    test "an out-of-range type returns -1" do
      assert Dsl.gettime(ctx(), 0) == -1
      assert Dsl.gettime(ctx(), 99) == -1
    end

    test "ignores the ctx (works detached)" do
      assert is_integer(Dsl.gettime(%{ctx() | game_state: nil}, 3))
    end
  end

  describe "getpartnerid/1" do
    test "reads game_state.partner_id" do
      assert Dsl.getpartnerid(ctx(partner_id: 4242)) == 4242
    end

    test "is 0 for an unmarried player" do
      assert Dsl.getpartnerid(ctx()) == 0
    end

    @tag :capture_log
    test "ends the script on a detached ctx (no player state)" do
      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.getpartnerid(%{ctx() | game_state: nil}))
    end
  end

  describe "getmonsterinfo/3" do
    test "returns MOB_NAME by numeric id or Aegis name" do
      assert Dsl.getmonsterinfo(ctx(), 1002, 1) == "Poring"
      assert Dsl.getmonsterinfo(ctx(), "PORING", 1) == "Poring"
    end

    test "returns the compatible defaults for missing mobs and unsupported selectors" do
      assert Dsl.getmonsterinfo(%{ctx() | game_state: nil}, -1, 1) == "null"
      assert Dsl.getmonsterinfo(ctx(), 1002, 2) == -1
    end
  end

  defp date_number(%NaiveDateTime{year: year, month: month, day: day}),
    do: year * 10_000 + month * 100 + day

  describe "client-packet effects short-circuit without a player" do
    test "cutin/3 returns the ctx unchanged when there is no char to send to" do
      c = %{ctx() | char_id: nil}
      assert Dsl.cutin(c, "kafra_01", 2) == c
    end

    test "readbook/3 returns the ctx unchanged when there is no char to send to" do
      c = %{ctx() | char_id: nil}
      assert Dsl.readbook(c, 7755, 1) == c
    end

    test "soundeffect/3 returns the ctx unchanged when there is no char to send to" do
      c = %{ctx() | char_id: nil}
      assert Dsl.soundeffect(c, "bragis_poem.wav", 0) == c
    end

    test "soundeffectall/3 is a no-op with no origin unit (no player, no npc_gid)" do
      c = %{ctx() | char_id: nil, npc_gid: nil}
      assert Dsl.soundeffectall(c, "election.wav", 0) == c
    end

    test "both are no-ops on an errored ctx" do
      c = %{ctx() | status: {:error, :boom}}
      assert Dsl.cutin(c, "img", 1) == c
      assert Dsl.readbook(c, 7755, 1) == c
      assert Dsl.soundeffect(c, "s.wav", 0) == c
      assert Dsl.soundeffectall(c, "s.wav", 0) == c
    end
  end
end
