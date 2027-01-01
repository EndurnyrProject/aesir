defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.Npctime do
  @moduledoc """
  Coordinates the souvenir photo countdown in the Arena reward room.

  ## Behavior

  - Announces six poses and cues the selected subject and any companions.
  - At 62 seconds returns the subject, hides the cast and releases the service.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_room.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "npctime", scope: :shared, unique_name: "npctime#arena"}]

  @impl true
  def on_talk(ctx), do: stopnpctimer(ctx)

  @impl true
  def on_event("OnStop", ctx), do: stopnpctimer(ctx)
  def on_event("OnStart", ctx), do: initnpctimer(ctx)

  def on_event("OnTimer2000", ctx),
    do: announce_pose(ctx, "Givu : You should keep time with popping emotion icons~")

  def on_event("OnTimer5000", ctx), do: announce_pose(ctx, "Emoticon : /lv")
  def on_event("OnTimer7000", ctx), do: announce_pose(ctx, " 3 ")
  def on_event("OnTimer8000", ctx), do: announce_pose(ctx, " 2 ")
  def on_event("OnTimer9000", ctx), do: announce_pose(ctx, " 1 ")
  def on_event("OnTimer10000", ctx), do: pose(ctx, "OnHeart")

  def on_event("OnTimer15000", ctx), do: announce_pose(ctx, "Emoticon : /gawi")
  def on_event("OnTimer17000", ctx), do: announce_pose(ctx, " 3 ")
  def on_event("OnTimer18000", ctx), do: announce_pose(ctx, " 2 ")
  def on_event("OnTimer19000", ctx), do: announce_pose(ctx, " 1 ")
  def on_event("OnTimer20000", ctx), do: pose(ctx, "OnSci")

  def on_event("OnTimer25000", ctx), do: announce_pose(ctx, "Emoticon : /no1")
  def on_event("OnTimer27000", ctx), do: announce_pose(ctx, " 3 ")
  def on_event("OnTimer28000", ctx), do: announce_pose(ctx, " 2 ")
  def on_event("OnTimer29000", ctx), do: announce_pose(ctx, " 1 ")
  def on_event("OnTimer30000", ctx), do: pose(ctx, "OnBest")

  def on_event("OnTimer35000", ctx), do: announce_pose(ctx, "Emoticon : /huk")
  def on_event("OnTimer37000", ctx), do: announce_pose(ctx, " 3 ")
  def on_event("OnTimer38000", ctx), do: announce_pose(ctx, " 2 ")
  def on_event("OnTimer39000", ctx), do: announce_pose(ctx, " 1 ")
  def on_event("OnTimer40000", ctx), do: pose(ctx, "OnOmg")

  def on_event("OnTimer45000", ctx), do: announce_pose(ctx, "Emoticon : /gg")
  def on_event("OnTimer47000", ctx), do: announce_pose(ctx, " 3 ")
  def on_event("OnTimer48000", ctx), do: announce_pose(ctx, " 2 ")
  def on_event("OnTimer49000", ctx), do: announce_pose(ctx, " 1 ")
  def on_event("OnTimer50000", ctx), do: pose(ctx, "OnKik")

  def on_event("OnTimer55000", ctx), do: announce_pose(ctx, "Emoticon : /kis")
  def on_event("OnTimer57000", ctx), do: announce_pose(ctx, " 3 ")
  def on_event("OnTimer58000", ctx), do: announce_pose(ctx, " 2 ")
  def on_event("OnTimer59000", ctx), do: announce_pose(ctx, " 1 ")
  def on_event("OnTimer60000", ctx), do: pose(ctx, "OnKis")

  def on_event("OnTimer62000", ctx) do
    ctx = announce_pose(ctx, "Time is over. Thank you for using my services.")
    id = get_server_temp_var(ctx, "arena_picture_id", 0)

    ctx
    |> movenpc("#arena_#{id}", 1, 1)
    |> donpcevent("#arena_1039::OnInit")
    |> set_server_temp_var("arena_picture", 0)
    |> stopnpctimer()
  end

  defp announce_pose(ctx, text), do: mapannounce(ctx, "prt_are_in", text, 1, 0xFFCE00)

  defp pose(ctx, event) do
    ctx = announce_pose(ctx, " ")
    id = get_server_temp_var(ctx, "arena_picture_id", 0)
    ctx = donpcevent(ctx, "#arena_#{id}::#{event}")

    if id == 6969 do
      ctx
      |> donpcevent("#arena_ss_2::#{event}")
      |> donpcevent("#arena_ss_3::#{event}")
      |> donpcevent("#arena_ss_4::#{event}")
    else
      ctx
    end
  end
end
