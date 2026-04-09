defmodule MetadataWeb.CoreComponents do
  @moduledoc """
  Provides core UI components for the dashboard.
  """
  use Phoenix.Component

  alias Phoenix.LiveView.JS

  attr :flash, :map, required: true

  def flash_group(assigns) do
    ~H"""
    <.flash kind={:info} flash={@flash} />
    <.flash kind={:error} flash={@flash} />
    """
  end

  attr :kind, :atom, required: true
  attr :flash, :map, required: true

  def flash(assigns) do
    ~H"""
    <div :if={msg = Phoenix.Flash.get(@flash, @kind)} class={"flash flash-#{@kind}"}>
      {msg}
      <button type="button" phx-click={JS.push("lv:clear-flash", value: %{key: @kind})} style="float:right; background:none; border:none; cursor:pointer; font-weight:bold;">&times;</button>
    </div>
    """
  end

  @doc """
  Renders a simple form.
  """
  attr :for, :any, required: true, doc: "the data structure for the form"
  attr :as, :any, default: nil, doc: "the server side parameter to collect all input under"
  attr :rest, :global, include: ~w(autocomplete name rel action enctype method novalidate target multipart)
  slot :inner_block, required: true
  slot :actions, doc: "the slot for form actions"

  def simple_form(assigns) do
    ~H"""
    <.form :let={f} for={@for} as={@as} {@rest}>
      <div style="display: flex; flex-direction: column; gap: 0.5rem;">
        {render_slot(@inner_block, f)}
        <div :for={action <- @actions} style="margin-top: 1rem; display: flex; gap: 0.5rem;">
          {render_slot(action, f)}
        </div>
      </div>
    </.form>
    """
  end

  @doc """
  Renders an input with label and error messages.
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :value, :any
  attr :type, :string, default: "text", values: ~w(checkbox color date datetime-local email file hidden month number password range search select tel text textarea time url week)
  attr :field, Phoenix.HTML.FormField, doc: "a form field struct from the form"
  attr :errors, :list, default: []
  attr :checked, :boolean, doc: "the checked flag for checkboxes"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options for select inputs"
  attr :rest, :global, include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength multiple pattern placeholder readonly required rows size step)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.type == "checkbox", do: field.name <> "[_toggle]", else: field.name end)
    |> assign_new(:value, fn ->
      case assigns.type do
        "checkbox" -> Phoenix.HTML.Form.normalize_value("checkbox", field.value)
        _ -> field.value
      end
    end)
    |> input()
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns = assign_new(assigns, :checked, fn ->
      Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
    end)

    ~H"""
    <div class="form-group">
      <label class="form-check">
        <input type="hidden" name={@name} value="false" />
        <input type="checkbox" id={@id} name={@name} value="true" checked={@checked} {@rest} />
        {@label}
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div class="form-group">
      <label :if={@label} class="form-label" for={@id}>{@label}</label>
      <select id={@id} name={@name} class="form-input" {@rest}>
        <option :if={@prompt} value="">{@prompt}</option>
        {Phoenix.HTML.Form.options_for_select(@options, @value)}
      </select>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div class="form-group">
      <label :if={@label} class="form-label" for={@id}>{@label}</label>
      <textarea id={@id} name={@name} class="form-input" rows="3" {@rest}>{Phoenix.HTML.Form.normalize_value("textarea", @value)}</textarea>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(assigns) do
    ~H"""
    <div class="form-group">
      <label :if={@label} class="form-label" for={@id}>{@label}</label>
      <input type={@type} name={@name} id={@id} value={Phoenix.HTML.Form.normalize_value(@type, @value)} class="form-input" {@rest} />
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  @doc "Renders form errors."
  slot :inner_block, required: true

  def error(assigns) do
    ~H"""
    <p class="form-error">
      {render_slot(@inner_block)}
    </p>
    """
  end

  @doc "Renders a back link."
  attr :navigate, :string, required: true

  def back(assigns) do
    ~H"""
    <.link navigate={@navigate} class="btn btn-outline btn-sm" style="margin-bottom: 1rem;">
      &larr; Back
    </.link>
    """
  end

  defp translate_error({msg, opts}) do
    Enum.reduce(opts, msg, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", fn _ -> to_string(value) end)
    end)
  end
end
