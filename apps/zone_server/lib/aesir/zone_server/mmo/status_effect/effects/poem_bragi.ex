defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.PoemBragi do
  @moduledoc "Renewal Bragi is a finite snapshot; pre-renewal holds a field buff that lingers on exit."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_poembragi,
    no_dispel: [renewal: true, pre_renewal: false],
    no_clear_buff: false,
    no_save: [renewal: false, pre_renewal: true],
    properties: [:buff],
    calc_flags: [:cast_time, :after_cast_delay],
    end_on_start: [
      renewal: [:sc_whistle, :sc_assncross, :sc_poembragi, :sc_appleidun],
      pre_renewal: []
    ],
    duration: 180_000,
    remove_on_death: false,
    remove_on_map_change: false,
    icon: :poembragi

  import Aesir.ZoneServer.Mmo.StatusEffect.Helpers

  alias Aesir.ZoneServer.Mmo.Skill.Unit.FieldSupport

  @impl true
  def on_apply(_target, instance, _context) do
    {:ok,
     put_state(instance, %{
       cast_time_reduction: instance.val2,
       delay_reduction: instance.val3
     })}
  end

  @impl true
  def cast_time_input(instance),
    do: {:bragi, Map.get(instance.state || %{}, :cast_time_reduction, 0)}

  @impl true
  def after_cast_delay_reduction(instance, _definition),
    do: Map.get(instance.state || %{}, :delay_reduction, 0)

  @impl true
  defdelegate on_run_out(target, instance), to: FieldSupport, as: :renew_song
end
