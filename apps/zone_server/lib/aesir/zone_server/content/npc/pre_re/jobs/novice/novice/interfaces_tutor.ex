defmodule Aesir.ZoneServer.Content.Npc.PreRe.Jobs.Novice.Novice.InterfacesTutor do
  @moduledoc """
  Teaches novice interface basics and directs trainees to their remaining courses.

  ## Behavior

  - Explains interface basics and base and job experience.
  - Grants lesson experience and records course progress.
  - Directs trainees to unfinished courses or field combat training.

  ## Credits

  - Original from rAthena, authors: Dr.Evil and MasterOfMuppets.
  - Elixir adaptation: transpiled and refactored by an LLM.
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "new_1-2",
        x: 99,
        y: 105,
        dir: 3,
        sprite: 751,
        name: "Interfaces Tutor",
        unique_name: "Interfaces Tutor#nv1"
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  alias Aesir.ZoneServer.Content.Npc.PreRe.Jobs.Novice.Novice.TrainingRooms

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> questinfo(0, 1, fn player ->
      TrainingRooms.novice_in?(player, :classroom) and get_char_var(player, :nov_get_item02) < 10
    end)
    |> questinfo(0, 2, fn player ->
      TrainingRooms.novice_in?(player, :classroom) and essential_courses_complete?(player)
    end)
  end

  @impl true
  def on_talk(ctx) do
    cond do
      essential_courses_complete?(ctx) -> completed_courses_menu(ctx)
      get_char_var(ctx, :nov_get_item02, 0) < 10 -> offer_interface_lesson(ctx)
      get_char_var(ctx, :nov_get_item03, 0) < 10 -> direct_to_skill_tutor(ctx)
      get_char_var(ctx, :nov_get_item04, 0) < 10 -> direct_to_item_tutor(ctx)
      true -> ctx
    end
  end

  defp essential_courses_complete?(ctx) do
    get_char_var(ctx, :nov_get_item02, 0) > 9 and
      get_char_var(ctx, :nov_get_item03, 0) > 9 and
      get_char_var(ctx, :nov_get_item04, 0) > 9
  end

  defp completed_courses_menu(ctx) do
    case ctx
         |> mes("[Kris]")
         |> mes(
           "You've completed all the essential courses. Have you spoken to the assistant tutors already? The field combat training will be your next course. Would you like to proceed?"
         )
         |> next()
         |> select(["Sure!", "No, I'll come back later.", "Send me to a town!"]) do
      {ctx, 1} ->
        ctx
        |> mes("[Kris]")
        |> mes(
          "Your next course is Field Combat training. Please listen carefully to your next trainer, and I hope you pass the course. Godspeed."
        )
        |> close()
        |> warp("new_1-2", 28, 178)

      {ctx, 2} ->
        ctx
        |> mes("[Kris]")
        |> mes(
          "Alright then. In the meantime, you might want to speak to the assistant tutors, as the basic information taught in the essential courses may not be enough for new adventurers."
        )
        |> next()
        |> mes("[Kris]")
        |> mes("Feel free to come back any time when you need my assistance.")
        |> close()

      {ctx, 3} ->
        ctx
        |> mes("[Kris]")
        |> mes(
          "So, would you like to be sent to a town? If you're confident that you've learned enough, head over to the right and speak to the ^3355FFKafra Employee^000000."
        )
        |> next()
        |> mes("[Kris]")
        |> mes(
          "The Kafra Services are very convenient once you get out into the real world. Their Teleport Service can be used to travel from town to town, and you can keep your items safe in the Kafra Storage."
        )
        |> next()
        |> mes("[Kris]")
        |> mes(
          "We may never meet again, but I hope you grow stronger and become a great adventurer. Godspeed."
        )
        |> close()

      {ctx, _choice} ->
        ctx
    end
  end

  defp offer_interface_lesson(ctx) do
    ctx =
      ctx
      |> mes("[Kris]")
      |> mes("Hello, may I see your")
      |> mes("proof of registration?")
      |> next()
      |> renew_expired_registration()
      |> mes("[Kris]")
      |> mes("Okay, now")
      |> mes("you're ready to go.")
      |> mes("In my class, I teach the")
      |> mes("use of the most basic")
      |> mes("interfaces.")
      |> next()
      |> mes("[Kris]")

    case ctx
         |> mes("#{char_name(ctx, 0)}.")
         |> mes("would you like to learn")
         |> mes("more about interface")
         |> mes("fundamentals?")
         |> next()
         |> select(["Yes.", "Nah, I'm a pro~", "Cancel."]) do
      {ctx, 1} -> interface_lesson(ctx)
      {ctx, 2} -> send_to_field_combat(ctx)
      {ctx, 3} -> ctx |> emotion(:profusely_sweat) |> close()
      {ctx, _choice} -> ctx
    end
  end

  defp renew_expired_registration(ctx) do
    if Rathena.truthy?(get_char_var(ctx, :NEW_MES_FLAG0, 0)) do
      ctx
      |> mes("[Kris]")
      |> mes(
        "Ah, #{char_name(ctx, 0)}, you've applied for an old training course that we no longer provide for our trainees. Let me issue a new proof of registration for you."
      )
      |> set_char_var(:NEW_MES_FLAG0, 0)
      |> set_char_var(:NEW_MES_FLAG1, 0)
      |> set_char_var(:NEW_MES_FLAG2, 0)
      |> set_char_var(:NEW_MES_FLAG3, 0)
      |> set_char_var(:NEW_MES_FLAG4, 0)
      |> set_char_var(:NEW_MES_FLAG5, 0)
      |> set_char_var(:NEW_LVUP0, 0)
      |> set_char_var(:NEW_LVUP1, 0)
      |> set_char_var(:NEW_JOBLVUP, 0)
      |> next()
    else
      ctx
    end
  end

  defp interface_lesson(ctx) do
    ctx =
      ctx
      |> mes("[Kris]")
      |> mes(
        "First, it's possible to move every interface window on your screen by dragging the window. Just click on the window, hold down the mouse button and move your mouse."
      )
      |> next()
      |> mes("[Kris]")
      |> mes(
        "Now, let me explain each interface window according to their default positions on your screen."
      )
      |> next()
      |> mes("[Kris]")
      |> mes(
        "At the upper left side of your screen, you will see a window with your character name and level. This is the ^3355FFBasic Information Window^000000."
      )
      |> next()
      |> mes("[Kris]")
      |> explain_base_experience()
      |> next()
      |> mes("[Kris]")
      |> mes(
        "At the bottom of the Basic Info Window, you will see two different experience gauge bars. The top bar is for your current Base Level, and the bottom one displays experience for your current Job Level."
      )
      |> next()
      |> mes("[Kris]")
      |> mes("When the Job Level")
      |> mes(
        "Experience bar is filled, you will earn a Job Level, and a ^3355FFSkill Point^000000. Skill Points are spent to learn skills for your character."
      )
      |> next()
      |> mes("[Kris]")
      |> mes("On the right side")
      |> mes("of the Basic Info window,")
      |> mes("you will see various")
      |> mes("Menu buttons.")
      |> next()
      |> mes("[Kris]")
      |> mes(
        "Clicking these Menu buttons will open other Interface Windows, such as the Inventory Window"
      )
      |> mes("or Party Window.")
      |> next()
      |> mes("[Kris]")
      |> mes("Now...")
      |> mes("The ^3355FFChat Window^000000 is")
      |> mes("located at the bottom")
      |> mes("of your screen.")
      |> next()
      |> mes("[Kris]")
      |> mes(
        "At the bottom right of the Chat Window, you should see 2 blue buttons. The left button allows you to change your chatting options."
      )
      |> next()
      |> mes("[Kris]")
      |> mes("The '^3355FFSend to All^000000' option")
      |> mes("allows you to chat with")
      |> mes("everyone on your screen.")
      |> next()
      |> mes("[Kris]")
      |> mes(
        "The '^3355FFSend to Party^000000' and '^3355FFSend to Guild^000000' options allows you to send messages to only members of your party or guild, regardless of how far they are."
      )
      |> next()
      |> mes("[Kris]")
      |> mes("You can drag the Scroll Bar")
      |> mes(
        "on the right side of the Chat Window to review a conversation. Since the Chat Window is always active, you won't have any problem communicating with other players."
      )
      |> next()
      |> mes("[Kris]")
      |> mes(
        "Now, one of the most important interfaces is the ^3355FFMini-Map^000000, located at the upper-right of your screen."
      )
      |> next()
      |> mes("[Kris]")
      |> mes(
        "The red dots on the Mini-Map indicate locations of ^3355FFWarp Portals^000000 which connect to different zones."
      )
      |> next()
      |> mes("[Kris]")
      |> mes(
        "If you've joined a party or a guild, the Mini-Map will also show you the location of your party or guild members if they are on the same map."
      )
      |> next()
      |> mes("[Kris]")
      |> mes("Please click the Menu buttons")
      |> mes(
        "on the right side of your Basic Info window and familiarize yourself with the other interfaces."
      )
      |> next()
      |> mes("[Kris]")
      |> mes(
        "Well, that was my brief overview on in-game interfaces. It might seem like a lot of information now, but it will soon become second nature."
      )
      |> explain_job_experience()

    ctx
    |> next()
    |> mes("[Kris]")
    |> mes(
      "Now, why don't you speak to Edwin? He will teach you more regarding the basic use of Skills. Ah, and let me give you a small present: a Tattered Novice Ninja Suit!"
    )
    |> set_char_var(:nov_get_item02, 12)
    |> give_item(2352, 1)
    |> close()
  end

  defp explain_base_experience(ctx) do
    if base_level(ctx) < 8 do
      ctx
      |> mes("Let me give you")
      |> mes("some experience points.")
      |> mes(
        "Keep an eye on your Basic Info Window and observe the change in your Base Level experience gauge."
      )
      |> next()
      |> mes("[Kris]")
      |> mes("Did you see...?")
      |> mes("As you gain experience,")
      |> mes("the experience gauge fills up.")
      |> mes("Once it is 100 % full, you gain an experience level, and the gauge is reset to 0.")
      |> set_char_var(:nov_get_item02, 10)
      |> grant_base_experience()
    else
      ctx
      |> mes("But...")
      |> mes("I guess you're already familiar with the Base Level experience gauge.")
    end
  end

  defp explain_job_experience(ctx) do
    if job_level(ctx) < 7 do
      ctx
      |> next()
      |> mes("[Kris]")
      |> mes(
        "Let me give you a little bit of Job experience points. Open your Skill Window and distribute your Skill Points into ^3355FFBasic Skills^000000."
      )
      |> set_char_var(:nov_get_item02, 11)
      |> grant_job_experience()
    else
      ctx
      |> mes("[Kris]")
      |> mes(
        "Your Job Level is much higher than I had expected. You must already know the basic information by now."
      )
    end
  end

  defp send_to_field_combat(ctx) do
    ctx
    |> mes("[Kris]")
    |> mes("Let me guide you")
    |> mes("to the Field Combat")
    |> mes("Training Course.")
    |> mes("You can come back any time if you feel that you need a review.")
    |> close()
    |> warp("new_1-2", 28, 178)
  end

  defp direct_to_skill_tutor(ctx) do
    case ctx
         |> mes("[Kris]")
         |> mes("How may I help you?")
         |> mes("Can I see your proof of registration?")
         |> next()
         |> mes("[Kris]")
         |> mes(
           "It seems that you haven't attended the Skill Information class yet. Please talk to a tutor to the very left of this room to attend his class."
         )
         |> next()
         |> select(["Thank you!", "I'm tired of classes~", "Cancel"]) do
      {ctx, 1} ->
        ctx
        |> mes("[Kris]")
        |> mes(
          "When you attend the Skill Information class, you'll gain a better understanding of the use of skills."
        )
        |> next()
        |> mes("[Kris]")
        |> mes(
          "Since the use of skills is integral to survival in Midgard, I strongly suggest that you attend the class. Come, I shall guide you there."
        )
        |> close()
        |> warp("new_1-2", 84, 107)

      {ctx, 2} ->
        offer_field_combat(ctx)

      {ctx, 3} ->
        ctx |> emotion(:profusely_sweat) |> close()

      {ctx, _choice} ->
        ctx
    end
  end

  defp direct_to_item_tutor(ctx) do
    case ctx
         |> mes("[Kris]")
         |> mes("How may I help you?")
         |> mes("Can I see your proof of registration?")
         |> next()
         |> mes("[Kris]")
         |> mes(
           "It looks like you still haven't attended the Item Information class yet. Please speak to the tutor to the very right of this room to attend her class."
         )
         |> next()
         |> select(["Thank you.", "I'm tired of classes~", "Cancel"]) do
      {ctx, 1} ->
        ctx
        |> mes("[Kris]")
        |> mes(
          "The Item Information class is very useful for you to learn how to use your Hot keys and Hot key bars. Come, let me guide you there."
        )
        |> close()
        |> warp("new_1-2", 115, 107)

      {ctx, 2} ->
        offer_field_combat(ctx)

      {ctx, 3} ->
        ctx |> emotion(:profusely_sweat) |> close()

      {ctx, _choice} ->
        ctx
    end
  end

  defp offer_field_combat(ctx) do
    case ctx
         |> mes("[Kris]")
         |> mes(
           "I see. In that case, you must be ready for the Field Combat Training Course. Shall I send you there right away?"
         )
         |> next()
         |> select(["No! W-wait!", "Please do~!"]) do
      {ctx, 1} ->
        ctx
        |> mes("[Kris]")
        |> mes("...?!")
        |> mes("O...kay then.")
        |> mes("Please come back")
        |> mes("when you're ready.")
        |> close()

      {ctx, 2} ->
        ctx
        |> mes("[Kris]")
        |> mes("Godspeed,")
        |> mes("young Novice.")
        |> close()
        |> warp("new_1-2", 28, 178)

      {ctx, _choice} ->
        ctx
    end
  end

  defp grant_base_experience(ctx) do
    case base_level(ctx) do
      1 -> getexp(ctx, 10, 0)
      2 -> getexp(ctx, 17, 0)
      3 -> getexp(ctx, 26, 0)
      4 -> getexp(ctx, 37, 0)
      5 -> getexp(ctx, 78, 0)
      6 -> getexp(ctx, 115, 0)
      7 -> getexp(ctx, 155, 0)
      _level -> ctx
    end
  end

  defp grant_job_experience(ctx) do
    case job_level(ctx) do
      1 -> getexp(ctx, 0, 10)
      2 -> getexp(ctx, 0, 18)
      3 -> getexp(ctx, 0, 28)
      4 -> getexp(ctx, 0, 40)
      5 -> getexp(ctx, 0, 91)
      6 -> getexp(ctx, 0, 151)
      _level -> ctx
    end
  end
end
