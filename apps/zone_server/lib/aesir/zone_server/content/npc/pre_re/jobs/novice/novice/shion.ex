defmodule Aesir.ZoneServer.Content.Npc.PreRe.Jobs.Novice.Novice.Shion do
  @moduledoc """
  Shion welcomes novices to the pre-renewal training grounds.

  ## Behavior

  - Explains movement and directs novices to the training castle.
  - Grants introductory experience as the conversation progresses.
  - Returns advanced trainees to the training grounds.

  ## Credits

  - Original from rAthena, authors: Dr.Evil and MasterOfMuppets.
  - Elixir adaptation: transpiled and refactored by an LLM.
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "new_1-1",
        x: 53,
        y: 114,
        dir: 4,
        sprite: 727,
        name: "Shion",
        unique_name: "Shion#nv1"
      },
      %{
        map: "new_2-1",
        x: 53,
        y: 114,
        dir: 4,
        sprite: 727,
        name: "Shion",
        unique_name: "Shion#nv2"
      },
      %{
        map: "new_3-1",
        x: 53,
        y: 114,
        dir: 4,
        sprite: 727,
        name: "Shion",
        unique_name: "Shion#nv3"
      },
      %{
        map: "new_4-1",
        x: 53,
        y: 114,
        dir: 4,
        sprite: 727,
        name: "Shion",
        unique_name: "Shion#nv4"
      },
      %{
        map: "new_5-1",
        x: 53,
        y: 114,
        dir: 4,
        sprite: 727,
        name: "Shion",
        unique_name: "Shion#nv5"
      }
    ]

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> questinfo(0, 1, fn player -> introduction_stage(player) == 0 end)
    |> questinfo(0, 2, fn player -> introduction_stage(player) in [1, 2] end)
  end

  defp introduction_stage(ctx) do
    if class(ctx) == :novice and not returning?(ctx), do: get_char_var(ctx, :nov_1st_cos)
  end

  defp returning?(ctx) do
    get_char_var(ctx, :nov_get_item04, 0) > 9 or get_char_var(ctx, :nov_get_item05, 0) > 9
  end

  @impl true
  def on_talk(ctx) do
    if returning?(ctx) do
      return_to_training(ctx)
    else
      greet(ctx, get_char_var(ctx, :nov_1st_cos, 0))
    end
  end

  defp return_to_training(ctx) do
    ctx
    |> mes("[Shion]")
    |> mes("Hm...?")
    |> mes("What are you")
    |> mes("still doing here?")
    |> mes("Oh, you used a ^3355FFButterfly Wing^000000, didn't you?")
    |> next()
    |> mes("[Shion]")
    |> mes("No, no, no~")
    |> mes(
      "You're supposed to use the Butterfly Wing when you want to go back to a town ^666666after^000000 completing your training here, alright?"
    )
    |> next()
    |> mes("[Shion]")
    |> mes("Now, let me send")
    |> mes("you back to the")
    |> mes("Training Grounds.")
    |> close()
    |> warp("new_1-2", 99, 99)
  end

  defp greet(ctx, progress) when progress > 2 do
    ctx
    |> mes("[Shion]")
    |> mes("The Training Grounds")
    |> mes("are located just past")
    |> mes("the bridge located")
    |> mes("to the right.")
    |> next()
    |> mes("[Shion]")
    |> mes("Although you'll")
    |> mes("be sitting through")
    |> mes("some classes, you")
    |> mes("won't regret it.")
    |> mes("Now, go for it!")
    |> close()
  end

  defp greet(ctx, 2) do
    ctx
    |> mes("[Shion]")
    |> mes("Hey...")
    |> mes("You little rascal!")
    |> next()
    |> mes("[Shion]")
    |> mes("Wait...")
    |> mes("Calm down Shion.")
    |> mes("You're a professional")
    |> mes("trainer! Don't get all")
    |> mes("upset at a Novice!")
    |> next()
    |> mes("[Shion]")
    |> mes(
      "Go and cross the bridge to the right, right now! ^666666*Ahem*^000000 You'll see and castle, and inside you can meet all sorts of tutors."
    )
    |> next()
    |> mes("[Shion]")
    |> mes(
      "If you can't see the entrance, just change your in-game camera angle by holding down the ^3355FFright Mouse button^000000 and dragging your mouse. Easy, right?"
    )
    |> next()
    |> mes("[Shion]")
    |> mes("To reset your camera angle,")
    |> mes("just double-click the right Mouse button. Okay then, take care!")
    |> next()
    |> mes("[Shion]")
    |> mes("Oh, and before you leave,")
    |> mes("learn how to treat a lady nice, okay? Then they might give you gifts like this!")
    |> set_char_var(:nov_1st_cos, 3)
    |> getexp(9, 0)
    |> close()
  end

  defp greet(ctx, 1) do
    ctx
    |> mes("[Shion]")
    |> mes("Huh...?")
    |> mes("Why are you")
    |> mes("still here?")
    |> mes("^666666*Sigh...*^000000")
    |> next()
    |> mes("[Shion]")
    |> mes(
      "Hey, when you enter the Training Grounds, you'll learn all sorts of things that will help you play the game. You'll even have the chance to get zeny and other rewards."
    )
    |> next()
    |> mes("[Shion]")
    |> mes("You can even gain")
    |> mes("experience like this!")
    |> set_char_var(:nov_1st_cos, 3)
    |> getexp(9, 0)
    |> next()
    |> mes("[Shion]")
    |> mes(
      "Everything you'll learn here in the Training Grounds will benefit your gameplay. So just think positive, okay?"
    )
    |> close()
  end

  defp greet(ctx, _progress) do
    {ctx, choice} =
      ctx
      |> mes("[Shion]")
      |> mes("Hello there~")
      |> mes("Welcome to the")
      |> mes("Training Grounds!")
      |> next()
      |> mes("[Shion]")
      |> mes("Let's see.")
      |> mes("Your name is...")
      |> mes("#{char_name(ctx, 0)}.")
      |> next()
      |> mes("[Shion]")
      |> mes("My name is Shion.")
      |> mes("Yes, this is the first time we've met, of course. Hahahaha~!")
      |> next()
      |> mes("[Shion]")
      |> mes("Now that we've met, is there anything I can help you with?")
      |> mes("I'm here for your questions~")
      |> next()
      |> select(["Where should I go?", "About Basic Interfaces.", "Who the crap are you?"])

    answer(ctx, choice)
  end

  defp answer(ctx, 1) do
    ctx
    |> mes("[Shion]")
    |> mes("Do you see the bridge to your")
    |> mes(
      "right side? Just cross the bridge and you'll arrive at a castle. All you have to do is walk inside!"
    )
    |> next()
    |> mes("[Shion]")
    |> mes("The entrance of the castle")
    |> mes(
      "is a ^4D4DFFspinning white light^000000. These portals are what allow you to move from one zone to another."
    )
    |> next()
    |> mes("[Shion]")
    |> mes("Do you know how to move?")
    |> mes("Left click on a spot, and you'll walk over to that spot. Piece of cake, huh?")
    |> next()
    |> mes("[Shion]")
    |> mes("So go for it!")
    |> mes("Basically, you must enter the castle in order to start your adventures.")
    |> next()
    |> farewell()
  end

  defp answer(ctx, 2) do
    ctx
    |> mes("[Shion]")
    |> mes("Basic Interfaces...")
    |> mes("Do you know what Click, Double-click and Drag mean?")
    |> next()
    |> mes("[Shion]")
    |> mes("When you press the")
    |> mes("left Mouse button once,")
    |> mes(
      "that is a click. When you press the mouse button twice in a row, that's a double-click."
    )
    |> next()
    |> mes("[Shion]")
    |> mes("Dragging is when you move your Mouse while holding down the")
    |> mes("Mouse button after clicking on something.")
    |> next()
    |> mes("[Shion]")
    |> mes("Before we start talking about")
    |> mes(
      "the Basic Interfaces, you should remember these terms, just because we'll be using them frequently."
    )
    |> next()
    |> mes("[Shion]")
    |> mes(
      "Inside the castle, there is a Basic Interfaces Tutor who can teach you the basics more clearly, okay? Enter the castle to start your training."
    )
    |> next()
    |> mes("[Shion]")
    |> mes("The entrance")
    |> mes("of the castle is")
    |> mes("a ^4D4DFFspinning white light^000000.")
    |> next()
    |> farewell()
  end

  defp answer(ctx, 3) do
    ctx
    |> mes("[Shion]")
    |> mes("Me? I'm Shion!")
    |> mes(
      "But that's a rude way of asking! I'm volunteering my time and effort here, so you've got to show me a little bit of respect at least!"
    )
    |> set_char_var(:nov_1st_cos, 2)
    |> close()
  end

  defp answer(ctx, _choice), do: ctx

  defp farewell(ctx) do
    ctx
    |> mes("[Shion]")
    |> mes("There are soldiers")
    |> mes("at the entrance, so don't")
    |> mes("worry about getting lost.")
    |> mes("Take care now~!")
    |> set_char_var(:nov_1st_cos, 1)
    |> close()
  end
end
