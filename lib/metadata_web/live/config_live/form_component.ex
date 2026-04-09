defmodule MetadataWeb.ConfigLive.FormComponent do
  use MetadataWeb, :live_component

  alias Metadata.Configs
  alias Metadata.Models.Config
  alias Metadata.YamlConfigParser
  alias Metadata.CloudInitSerializer

  @impl true
  def update(%{config: config} = assigns, socket) do
    initial_yaml = build_initial_yaml(config)

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:initial_yaml, initial_yaml)
     |> assign(:yaml_error, nil)}
  end

  defp build_initial_yaml(%Config{} = config) do
    CloudInitSerializer.to_full_template(config)
  end

  @impl true
  def handle_event("save", params, socket) do
    yaml = get_in(params, ["config", "yaml_content"]) || ""
    mac  = get_in(params, ["config", "mac"]) || (socket.assigns.config.mac || "")

    mac_clean = Config.do_normalize_mac(to_string(mac))

    case YamlConfigParser.parse(yaml, mac_clean) do
      {:ok, config_params} ->
        save_config(socket, socket.assigns.action, config_params)

      {:error, reason} ->
        {:noreply, assign(socket, :yaml_error, "YAML parse error: #{reason}")}
    end
  end

  defp save_config(socket, :new, params) do
    case Configs.create_config(params) do
      {:ok, config} ->
        # Let the parent handle flash and navigation ... calling push_patch from
        # inside a LiveComponent while the parent simultaneously unmounts it
        # causes a phx_error crash.
        notify_parent({:saved, config, "Config created"})
        {:noreply, socket}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :yaml_error, format_errors(changeset))}
    end
  end

  defp save_config(socket, :edit, params) do
    case Configs.update_config(socket.assigns.config, params) do
      {:ok, config} ->
        notify_parent({:saved, config, "Config updated"})
        {:noreply, socket}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :yaml_error, format_errors(changeset))}
    end
  end

  defp format_errors(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {k, v}, acc ->
        String.replace(acc, "%{#{k}}", to_string(v))
      end)
    end)
    |> flatten_errors("", [])
    |> Enum.join("; ")
  end

  # Recursively flatten nested changeset error maps into a list of "field: msg" strings.
  defp flatten_errors(errors, prefix, acc) when is_map(errors) do
    Enum.reduce(errors, acc, fn {field, val}, acc ->
      key = if prefix == "", do: to_string(field), else: "#{prefix}.#{field}"
      flatten_errors(val, key, acc)
    end)
  end

  defp flatten_errors(errors, key, acc) when is_list(errors) do
    Enum.reduce(errors, acc, fn
      msg, acc when is_binary(msg) -> ["#{key}: #{msg}" | acc]
      nested, acc when is_map(nested) -> flatten_errors(nested, key, acc)
      _, acc -> acc
    end)
  end

  defp flatten_errors(_, _, acc), do: acc

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})

end
