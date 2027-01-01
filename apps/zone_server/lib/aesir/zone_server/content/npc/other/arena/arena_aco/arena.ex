defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Arena do
  @moduledoc """
  Entrance trigger that starts the Acolyte Class course.

  ## Behavior

  - Clears the course, then starts the Acolyte course for Acolytes and the Priest course for
    their second and later jobs.
  - Switches itself off until the waiting room sends in the next challenger.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_5-1",
        x: 100,
        y: 12,
        dir: 0,
        sprite: -1,
        name: "arena",
        scope: :shared,
        unique_name: "arena#aco",
        trigger: {5, 5}
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("allkill#aco::OnEnable")
    |> start_course()
    |> disablenpc("arena#aco")
  end

  defp start_course(ctx) do
    if Rathena.job_id(base_job(ctx)) == Rathena.job_id(:acolyte),
      do: donpcevent(ctx, "arena_aco1::OnStart"),
      else: donpcevent(ctx, "arena_aco2::OnStart")
  end
end
