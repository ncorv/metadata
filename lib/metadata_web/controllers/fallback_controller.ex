defmodule MetadataWeb.FallbackController do
  @moduledoc "Centralized error handling for controller `with` pipelines."
  use Phoenix.Controller, formats: [:json]

  @type error_term() ::
    {:error, :not_found}
    | {:error, {:not_found, String.t()}}
    | {:error, {:bad_request, String.t()}}
    | {:error, Ecto.Changeset.t()}

  @spec call(Plug.Conn.t(), error_term()) :: Plug.Conn.t()
  def call(conn, {:error, :not_found}) do
    conn
    |> put_status(:not_found)
    |> json(%{error: "not found"})
  end

  def call(conn, {:error, {:not_found, msg}}) when is_binary(msg) do
    conn
    |> put_status(:not_found)
    |> json(%{error: msg})
  end

  def call(conn, {:error, {:bad_request, msg}}) when is_binary(msg) do
    conn
    |> put_status(:bad_request)
    |> json(%{error: msg})
  end

  def call(conn, {:error, %Ecto.Changeset{} = changeset}) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{errors: changeset_errors(changeset)})
  end

  @doc "Format changeset errors into a JSON-friendly map."
  @spec changeset_errors(Ecto.Changeset.t()) :: %{optional(atom()) => [String.t()]}
  def changeset_errors(%Ecto.Changeset{} = changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
