defmodule Aesir.ZoneServer.Content.Npc.PreRe.Jobs.Novice.Novice.Helper do
  @moduledoc """
  Teaches novice combat fundamentals and prepares trainees for field combat.

  ## Behavior

  - Introduces battle controls and equipment preparation.
  - Offers repeatable lessons on monsters, experience, and item drops.
  - Grants initial training experience according to the trainee's base level.

  ## Credits

  - Original from rAthena, authors: Dr.Evil and MasterOfMuppets.
  - Elixir adaptation: transpiled and refactored by an LLM.
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "new_1-2",
        x: 17,
        y: 182,
        dir: 5,
        sprite: 84,
        name: "Helper",
        unique_name: "Helper#nv"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.PreRe.Jobs.Novice.Novice.TrainingRooms

  @impl true
  def on_event("OnInit", ctx) do
    questinfo(ctx, 0, 1, fn player ->
      TrainingRooms.novice_in?(player, :combat) and get_char_var(player, :nov_2nd_cos) == 0
    end)
  end

  @impl true
  def on_talk(ctx) do
    if get_char_var(ctx, :nov_2nd_cos, 0) < 11 do
      introduce_combat_training(ctx)
    else
      ctx
      |> mes("[Elmeen]")
      |> mes("Which subject")
      |> mes("shall I expain?")
      |> next()
      |> choose_subject(:returning)
    end
  end

  defp introduce_combat_training(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Elmeen]")
      |> mes("Congratulations!")
      |> mes(
        "You have passed the 1st training course! Wow~ I guess now you understand a little bit more about Ragnarok Online."
      )
      |> next()
      |> mes("[Elmeen]")
      |> mes(
        "You will learn the fundamentals of actual battle through this class. If you did your best through the Informative class, you are supposed to have been given some starting equipment."
      )
      |> next()
      |> mes("[Elmeen]")
      |> mes("Please check your")
      |> mes(
        "equipment before you engaging in battle. Are you sure you've equipped all of your equipment, your weapons and armor?"
      )
      |> next()
      |> select(["Yes", "No"])

    case choice do
      1 -> begin_combat_instruction(ctx)
      2 -> warn_about_equipment(ctx)
      _ -> ctx
    end
  end

  defp begin_combat_instruction(ctx) do
    ctx
    |> mes("[Elmeen]")
    |> mes(
      "First, you place the cursor on a monster. When you left click, you will hit the monster once."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "If you are too lazy to keep left clicking, left click on the monster while holding the '^4D4DFFCtrl^000000' key. You will then continue attacking the monster until one of you is dead, or you run away."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "You can also just hold down the left mouse button while the cursor is on the monster. Still, there are some people who are even too lazy to use the '^4D4DFFCtrl^000000' key every time they attack a monster."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "If you're one of them, type the command ^E79E29//nc^000000 in your Chat Window. Then, when you left click"
    )
    |> mes("a monster, you'll just continuously attack it!")
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "If a monster happens to have the Undead property, you can use the 'Heal' skill to attack if you happen to have it."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "When you use the Heal skill while holding down the '^4D4DFFShift^000000' key, you can target the monster with the Heal skill to damage it."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Of course for this skill, we do have a very convenient option for lazy people too. Type the command ^E79E29//ns^000000 in your Chat Window."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "This will allow you to attack monsters by using the Heal skill without holding the shift key. Handy, huh?"
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Do you understand these battle commands? Now, I will teaching you about monster behaviors and properties, experience gained through battle, and items you can earn from dead monsters."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Field Combat Training can be actually be pretty dangerous for new adventurers. Let me give you"
    )
    |> mes("a little more strength through the power of my magic.")
    |> next()
    |> mes("[Elmeen]")
    |> mes("Haaaaaaa~!")
    |> grant_training_strength()
    |> next()
    |> mes("[Elmeen]")
    |> mes("Which subject")
    |> mes("should I cover")
    |> mes("first for you?")
    |> next()
    |> choose_subject(:first_visit)
  end

  defp grant_training_strength(ctx) do
    if get_char_var(ctx, :nov_2nd_cos, 0) < 1 do
      grant_level_strength(ctx, base_level(ctx))
    else
      ctx
    end
  end

  defp grant_level_strength(ctx, 1), do: ctx |> set_char_var(:nov_2nd_cos, 12) |> getexp(9, 0)
  defp grant_level_strength(ctx, 2), do: ctx |> set_char_var(:nov_2nd_cos, 13) |> getexp(16, 0)
  defp grant_level_strength(ctx, 3), do: ctx |> set_char_var(:nov_2nd_cos, 14) |> getexp(25, 0)
  defp grant_level_strength(ctx, 4), do: ctx |> set_char_var(:nov_2nd_cos, 15) |> getexp(36, 0)
  defp grant_level_strength(ctx, 5), do: ctx |> set_char_var(:nov_2nd_cos, 16) |> getexp(77, 0)
  defp grant_level_strength(ctx, 6), do: ctx |> set_char_var(:nov_2nd_cos, 17) |> getexp(112, 0)

  defp grant_level_strength(ctx, level) when level >= 7,
    do: ctx |> set_char_var(:nov_2nd_cos, 18) |> getexp(153, 0)

  defp grant_level_strength(ctx, _level), do: ctx

  defp choose_subject(ctx, visit) do
    {ctx, choice} = select(ctx, ["Monsters", "Experience", "Items", "Quit."])

    case choice do
      1 -> ctx |> explain_monsters(visit) |> choose_subject(visit)
      2 -> ctx |> explain_experience() |> choose_subject(visit)
      3 -> ctx |> explain_items() |> choose_subject(visit)
      4 -> end_conversation(ctx)
      _ -> choose_subject(ctx, visit)
    end
  end

  defp explain_monsters(ctx, visit) do
    ctx
    |> mes("[Elmeen]")
    |> mes(
      "There are many aggressive monsters that will attack you first before you even approach them. "
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "There are also a few monsters that will cooperate with others of their kind. Attack one of them, and the whole pack of them will swarm around you, seeking revenge."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Every monster can be specified by their types, sizes and properties. For example, there are Demi-human, Brute, Holy and Demon property monsters out there."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "When you're aware of what property a monster is, you can use that knowledge to help you in battle."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "If you manage to get cards for that increase your damage upon certain monster properties, or reduce damage from specific monster properties, you'll have a much easier time in battle."
    )
    |> next()
    |> mes("[Elmeen]")
    |> explain_monster_sizes(visit)
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Also, each weapon has its strengths and weaknesses. The size of the weapon will affect the damage it will deal to monsters."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "For example, Dagger class weapons do 100 % damage on small sized monsters but only inflict 50 % on large monsters."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Common monster properties include Water, Wind, Earth, Fire, Shadow, Ghost and Holy. If you attack a monster with an opposing property, you can inflict additional damage~"
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes("But if you attack a monster with")
    |> mes(
      "a skill or weapon that inflicts damage of the same property as the monster, the damage will be greatly reduced, or completely negated. You might even heal the monster!"
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "In the case of Ghost property monsters, normal weapons cannot do any harm. However, a weapon with any other property will be able to deal out some damage."
    )
    |> next()
  end

  defp explain_monster_sizes(ctx, :first_visit) do
    ctx
    |> mes(
      "Monsters are separated by their size: small, medium and large. There are a few cards that allow you to do more damage to"
    )
    |> mes("a specific monster size.")
  end

  defp explain_monster_sizes(ctx, :returning) do
    mes(
      ctx,
      "Monsters are separated by their size: small, medium and large. There are a few cards that allow you to do more damage to a specific monster size."
    )
  end

  defp explain_experience(ctx) do
    ctx
    |> mes("[Elmeen]")
    |> mes(
      "Basically, a character who deals the most damage on a monster receives the most experience points from the monster."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Therefore, you receive a certain percentage of experience points in proportion to the damage you've inflicted on the monster, compared to its total HP."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Let's say, there is a character named 'Z.' Z does 65 damage on a monster that has 100 total HP and gives 1000 experience points when it's dead. So, Z will receive 650 experience points."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes("However, this rule applies differently following certain situations.")
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "If there are two people who both did 65 damage on the same monster, the experience points that each will receive differs, depending on the monster's remaining HP."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "For instance, somebody does damage to a monster while you're already hitting it, and he did the same amount of damage you did."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "In this case, you will receive 2//3 of the whole experience points that monster can give you, the other one will receive 1//3."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "However, attacking a monster that somebody already started to hit is not suggested in Ragnarok Online. That action is regarded as ill-mannered behavior."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "For party play, the party master can set the experience distribution to the equally share option."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "With this method, party members can share their experience according to the their character levels, and the number of members in the party."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Also, there is the experience benefit for party play which allows you to gain more experience points than playing solo. You can take advantage of this system for faster leveling."
    )
    |> next()
  end

  defp explain_items(ctx) do
    ctx
    |> mes("[Elmeen]")
    |> mes("When you kill monsters,")
    |> mes(
      "you can obtain items by chance. Furthermore, certain characters can use the 'Steal' skill in order to steal items from monsters."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "Don't you worry about the Steal skill causing you to not find any items after you kill them. Using the Steal skill does not at all affect the item drop rate for monsters once they're killed."
    )
    |> next()
    |> mes("[Elmeen]")
    |> mes(
      "When a group of people kill a monster, the person who did the most damage receives priority in picking up item drops."
    )
    |> next()
  end

  defp warn_about_equipment(ctx) do
    ctx
    |> mes("[Elmeen]")
    |> mes(
      "Please take care of the equipment you've received through the training courses. Once you lose the equipment, you can never get them back."
    )
    |> close()
  end

  defp end_conversation(ctx) do
    ctx
    |> mes("[Elmeen]")
    |> mes("Feel free to")
    |> mes("ask me if you")
    |> mes("have any questions.")
    |> close()
  end
end
