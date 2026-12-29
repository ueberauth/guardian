if Code.ensure_loaded?(Plug) do
  defmodule Guardian.Plug.VerifyCookie do
    @moduledoc """
    Looks for and validates a token found in the request cookies.

    This module is deprecated in favor of using
    `Guardian.Plug.VerifySession` or the `Guardian.Plug.VerifyHeader`
    plug with the `:refresh_from_cookie` option

    In the case where either:

    1. The cookies are not loaded
    2. A token is already found for `:key`

    This plug will not do anything.

    This, like all other Guardian plugs, requires a Guardian pipeline to be setup.
    It requires an implementation module, an error handler and a key.

    These can be set either:

    1. Upstream on the connection with `plug Guardian.Plug.Pipeline`
    2. Upstream on the connection with `Guardian.Plug.Pipeline.{put_module, put_error_handler, put_key}`
    3. Inline with an option of `:module`, `:error_handler`, `:key`

    If a token is found but is invalid, the error handler will be called with
    `auth_error(conn, {:invalid_token, reason}, opts)`

    If a token is expired, the error handler WON'T be called, the error can be
    handled with the ensure_authenticated plug

    Once a token has been found it will be exchanged for an access (default) token.
    This access token will be placed into the session and connection.

    They will be available using `Guardian.Plug.current_claims/2` and `Guardian.Plug.current_token/2`.

    Tokens from cookies should be of type `refresh` and have a relatively long life.
    They will be exchanged for `access` tokens (default).

    Options:

    * `:key` - The location of the token (default `:default`)
    * `:exchange_from` - The type of the cookie (default `"refresh"`)
    * `:exchange_to` - The type of token to provide. Defaults to the
      implementation modules `default_type`
    * `:ttl` - The time to live of the exchanged token. Defaults to configured values.
    * `:halt` - Whether to halt the connection in case of error. Defaults to `true`
    * `:claims` - The literal claims the cookie must satisfy. `typ` is ignored here, use
      `:exchange_from` to restrict the type of the cookie.
    """

    import Plug.Conn
    import Guardian.Plug.Keys
    import Guardian.Plug, only: [find_token_from_cookies: 2]

    alias Guardian.Plug.Pipeline
    alias Guardian.Token.Verify

    @behaviour Plug

    @impl Plug
    @spec init(opts :: Keyword.t()) :: Keyword.t()
    @deprecated "Use Guardian.Plug.VerifySession or Guardian.Plug.VerifyHeader plug with `:refresh_from_cookie` option."
    def init(opts), do: opts

    @impl Plug
    @spec call(conn :: Plug.Conn.t(), opts :: Keyword.t()) :: Plug.Conn.t()
    def call(conn, opts) do
      refresh_from_cookie(conn, opts)
    end

    def refresh_from_cookie(conn, opts), do: refresh_from_cookie(conn, opts, [])

    # `parent_opts` are the options of the verify plug that fell back to the cookie. Its `:claims`
    # and `:max_age` restrict who may pass, so they have to hold for the cookie as well.
    @doc false
    @spec refresh_from_cookie(Plug.Conn.t(), Keyword.t(), Keyword.t()) :: Plug.Conn.t()
    def refresh_from_cookie(%{req_cookies: %Plug.Conn.Unfetched{}} = conn, opts, parent_opts) do
      conn
      |> fetch_cookies()
      |> refresh_from_cookie(opts, parent_opts)
    end

    def refresh_from_cookie(conn, opts, parent_opts) do
      {cookie_claims, type_claims} = claims_to_check(opts, parent_opts)
      opts = inherit_max_age(opts, parent_opts)

      with nil <- Guardian.Plug.current_token(conn, opts),
           {:ok, token} <- find_token_from_cookies(conn, opts),
           module <- Pipeline.fetch_module!(conn, opts),
           key <- storage_key(conn, opts),
           exchange_from <-
             Keyword.get(opts, :exchange_from, "refresh"),
           default_type <- module.default_token_type(),
           exchange_to <- Keyword.get(opts, :exchange_to, default_type),
           active_session? <- Guardian.Plug.session_active?(conn),
           exchange_opts <- Guardian.Plug.resolve_secret(conn, opts),
           {:ok, _} <- Verify.verify_literal_claims(%{"typ" => to_string(exchange_to)}, type_claims, opts),
           :ok <- verify_cookie_claims(module, token, cookie_claims, exchange_opts),
           {:ok, _old, {new_t, new_c}} <-
             Guardian.exchange(module, token, exchange_from, exchange_to, exchange_opts) do
        conn
        |> Guardian.Plug.put_current_token(new_t, key: key)
        |> Guardian.Plug.put_current_claims(new_c, key: key)
        |> maybe_put_in_session(active_session?, new_t, opts)
      else
        :no_token_found ->
          conn

        # Let the ensure_authenticated plug handle the token expired later in the pipeline
        {:error, :token_expired} ->
          conn

        {:error, reason} ->
          conn
          |> Pipeline.fetch_error_handler!(opts)
          |> apply(:auth_error, [conn, {:invalid_token, reason}, opts])
          |> Guardian.Plug.maybe_halt(opts)

        _ ->
          conn
      end
    end

    defp claims_to_check(opts, parent_opts) do
      {type_claims, parent_claims} = parent_opts |> literal_claims() |> Map.split(["typ"])
      own_claims = opts |> literal_claims() |> Map.delete("typ")

      # Both levels apply, which one check can only express when they agree.
      merged = Map.merge(own_claims, parent_claims)
      cookie_claims = if Map.merge(parent_claims, own_claims) == merged, do: [merged], else: [parent_claims, own_claims]

      {cookie_claims, type_claims}
    end

    defp literal_claims(opts) do
      (Keyword.get(opts, :claims) || %{})
      |> Enum.into(%{})
      |> Guardian.stringify_keys()
    end

    defp inherit_max_age(opts, parent_opts) do
      case Keyword.fetch(parent_opts, :max_age) do
        {:ok, max_age} -> Keyword.put_new(opts, :max_age, max_age)
        :error -> opts
      end
    end

    # Checked before the exchange because it replaces claims such as `iss` and runs `on_exchange`.
    defp verify_cookie_claims(module, token, claims, opts) do
      claims
      |> Enum.reject(&(&1 == %{}))
      |> Enum.find_value(:ok, fn to_check ->
        case Guardian.decode_and_verify(module, token, to_check, opts) do
          {:ok, _claims} -> nil
          error -> expired_error(module, token, opts) || error
        end
      end)
    end

    # Literal claims are compared before the expiry, but an expired cookie is not an invalid one.
    defp expired_error(module, token, opts) do
      token_module = Guardian.token_module(module)

      with {:ok, claims} <- token_module.decode_token(module, token, opts),
           {:error, :token_expired} = error <- token_module.verify_claims(module, claims, opts) do
        error
      else
        _ -> nil
      end
    end

    defp maybe_put_in_session(conn, false, _, _), do: conn

    defp maybe_put_in_session(conn, true, token, opts) do
      key = conn |> storage_key(opts) |> token_key_string()
      put_session(conn, key, token)
    end

    defp storage_key(conn, opts), do: Pipeline.fetch_key(conn, opts)
  end
end
