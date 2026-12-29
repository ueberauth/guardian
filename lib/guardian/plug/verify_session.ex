if Code.ensure_loaded?(Plug) do
  defmodule Guardian.Plug.VerifySession do
    @moduledoc """
    Looks for and validates a token found in the session.

    In the case where either:

    1. The session is not loaded
    2. A token is already found for `:key`
    3. No token is found on the session

    This plug will not do anything.

    This, like all other Guardian plugs, requires a Guardian pipeline to be setup.
    It requires an implementation module, an error handler and a key.

    These can be set either:

    1. Upstream on the connection with `plug Guardian.Plug.Pipeline`
    2. Upstream on the connection with `Guardian.Plug.Pipeline.{put_module, put_error_handler, put_key}`
    3. Inline with an option of `:module`, `:error_handler`, `:key`

    If a token is found but is invalid, the error handler will be called with
    `auth_error(conn, {:invalid_token, reason}, opts)`.

    Once a token has been found it will be decoded, the token and claims will
    be put onto the connection.

    They will be available using `Guardian.Plug.current_claims/2` and `Guardian.Plug.current_token/2`.

    Options:

    * `:claims` - The literal claims to check to ensure that a token is valid.
      With `verify_token_type: true` in the implementation module's configuration, `typ` defaults
      to its `default_token_type`.
    * `:max_age` - If the token has an "auth_time" claim, check it is not older than the maximum age.
    * `:refresh_from_cookie` - Looks for and validates a token found in the request cookies. (default `false`)

    Any other option is forwarded to `Guardian.decode_and_verify/4`, and from there to the token
    module. For `Guardian.Token.Jwt` this includes:

    * `secret` - The secret used to verify the token, overriding the implementation module's
      `:secret_key` configuration. Accepts any value resolvable by `Guardian.Config`, including
      a `{module, function, args}` tuple, or a one argument function that receives the connection
      and returns the secret. See `Guardian.Plug.resolve_secret/2` and
      [Runtime secrets](plug-runtime-secrets.html).

    Refresh from cookie option

    * `:key` - The location of the token (default `:default`)
    * `:exchange_from` - The type of the cookie (default `"refresh"`)
    * `:exchange_to` - The type of token to provide. Defaults to the
      implementation modules `default_type`
    * `:ttl` - The time to live of the exchanged token. Defaults to configured values.
    * `:halt` - Whether to halt the connection in case of error. Defaults to `true`
    * `:max_age` - Overrides the `:max_age` of this plug for the cookie.

    The `:claims` and `:max_age` options of this plug also apply to a request authenticated from
    the cookie. The cookie must satisfy every literal claim except `typ`, which is compared with
    `:exchange_to` because the cookie itself has the `:exchange_from` type.
    """

    import Plug.Conn
    import Guardian.Plug.Keys

    alias Guardian.Plug.{Pipeline, TokenVerifier}

    @behaviour Plug

    @impl Plug
    @spec init(opts :: Keyword.t()) :: Keyword.t()
    def init(opts), do: opts

    @impl Plug
    @spec call(conn :: Plug.Conn.t(), opts :: Keyword.t()) :: Plug.Conn.t()
    def call(conn, opts) do
      if Guardian.Plug.session_active?(conn) do
        TokenVerifier.call(conn, opts, &find_token_from_session/2)
      else
        conn
      end
    end

    defp find_token_from_session(conn, opts) do
      key = conn |> Pipeline.fetch_key(opts) |> token_key_string()
      token = get_session(conn, key)
      if token, do: {:ok, token}, else: :no_token_found
    end
  end
end
