defmodule MetadataWeb.ControllerHelpers do
  @moduledoc """
  Shared validation helpers for controller `with` pipelines.

  Every function returns `{:ok, value}` or `{:error, {status_atom, message}}`,
  making them composable inside `with` chains. The error tuples are handled by
  `MetadataWeb.FallbackController`.
  """

  alias Metadata.Configs
  alias Metadata.Instances
  alias Metadata.Models.{Config, Instance}

  @type error_tuple() :: {:error, {:bad_request | :not_found, String.t()}}

  @doc "Extracts and validates that a MAC address is present."
  @spec require_mac(map()) :: {:ok, String.t()} | error_tuple()
  def require_mac(%{"mac" => mac}) when is_binary(mac) and mac != "", do: {:ok, mac}
  def require_mac(_), do: {:error, {:bad_request, "mac query parameter is required"}}

  @doc "Extracts and validates that a stage parameter is present."
  @spec require_stage(map()) :: {:ok, String.t()} | error_tuple()
  def require_stage(%{"stage" => stage}) when is_binary(stage) and stage != "", do: {:ok, stage}
  def require_stage(_), do: {:error, {:bad_request, "stage parameter is required"}}

  @doc "Extracts and validates that an `instance` key is present in params."
  @spec require_params(map(), String.t()) :: {:ok, term()} | error_tuple()
  def require_params(params, key) do
    case Map.get(params, key) do
      nil -> {:error, {:bad_request, "expected {\"#{key}\": {...}}"}}
      val -> {:ok, val}
    end
  end

  @doc "Fetches an instance by MAC, returning a tagged tuple."
  @spec fetch_instance(String.t()) :: {:ok, Instance.t()} | error_tuple()
  def fetch_instance(mac) do
    case Instances.get_instance(mac) do
      nil -> {:error, {:not_found, "no instance for mac #{mac}"}}
      instance -> {:ok, instance}
    end
  end

  @doc "Fetches a config by MAC, returning a tagged tuple."
  @spec fetch_config(String.t()) :: {:ok, Config.t()} | error_tuple()
  def fetch_config(mac) do
    case Configs.get_config(mac) do
      nil -> {:error, {:not_found, "no config found for mac #{mac}"}}
      config -> {:ok, config}
    end
  end
end
