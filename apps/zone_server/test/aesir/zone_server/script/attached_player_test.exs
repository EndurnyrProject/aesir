defmodule Aesir.ZoneServer.Script.AttachedPlayerTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Net.Cutin
  alias Aesir.Net.NpcDialog
  alias Aesir.Net.NpcInteract
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Script.Interaction
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.SessionState

  @gid 0x5000_0077

  defmodule MenuNpc do
    use Aesir.ZoneServer.Npc, spawn: []

    @impl true
    def on_talk(ctx), do: ctx |> mes("Where to?") |> select(["Home", "Away"])
  end

  setup :set_mimic_from_context

  for source <- [{:npc, :menu_npc}, {:item, 601}] do
    test "the frames of a script started by #{inspect(source)} go through the session" do
      test_pid = self()

      left_connection =
        spawn_link(fn ->
          receive do
            frame -> send(test_pid, {:sent_directly, frame})
          end
        end)

      ctx =
        build(:script_ctx,
          source: unquote(Macro.escape(source)),
          connection_pid: left_connection,
          npc_gid: @gid
        )

      {:ok, script} = Interaction.start(self(), MenuNpc, ctx)
      assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :MENU, text: "Where to?"}}}

      send(script, {:npc_interact, %NpcInteract{npc_id: @gid, response: {:cancel, true}}})
      assert_receive {:send, _, {:cutin, %Cutin{image: "", type: 255}}}
      refute_received {:sent_directly, _frame}
    end
  end

  test "the session passes a script's frame once to the connection it has now" do
    state = %SessionState{game_state: build(:player_state), connection_pid: self()}
    frame = {:send, :world, {:cutin, %Cutin{image: "", type: 255}}}

    assert PlayerSession.handle_info(frame, state) == {:noreply, state}
    assert_received ^frame
    refute_received ^frame
  end

  @tag :capture_log
  test "an NPC whose node is gone runs nothing and leaves the session alive" do
    gone = "gone@127.0.0.1"
    pid = <<131, 88, 119, byte_size(gone), gone::binary, 1::32, 0::32, 1::32>>
    npc_pid = :erlang.binary_to_term(pid)

    assert NpcSession.call_home(npc_pid, @gid, Kernel, :send, [self(), :ran]) ==
             {:error, :unconfirmed}

    refute_received :ran
  end

  for reason <- [:not_online, :unconfirmed] do
    test "status commands go on and send nothing again when the player's node answers #{reason}" do
      test_pid = self()

      stub(Directory, :on_node, fn id, _module, function, _args ->
        send(test_pid, {:sent, id, function})
        {:error, unquote(reason)}
      end)

      ctx = build(:script_ctx, session_pid: self())
      id = ctx.char_id

      assert Dsl.sc_start(ctx, :sc_blessing, 60_000, 10) == ctx
      assert_received {:sent, ^id, _start}
      refute_received {:sent, _id, _function}

      assert Dsl.sc_end(ctx, :sc_blessing) == ctx
      assert_received {:sent, ^id, _end}
      refute_received {:sent, _id, _function}
    end
  end
end
