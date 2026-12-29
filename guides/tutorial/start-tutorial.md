# Getting Started with Guardian

This tutorial adds username and password login to a new Phoenix 1.8 application. It covers:

* Setting up Guardian
* Logging in and out with a session
* Protecting routes

Authentication has two parts: a challenge (prove who you are) and verification (has this request already proven it?). Guardian handles the second part. The first is up to your application. Here it is a password hashed with [Argon2](https://hexdocs.pm/argon2_elixir).

> #### Do you need Guardian? {: .info}
>
> If your application only needs browser sessions, [`mix phx.gen.auth`](https://hexdocs.pm/phoenix/mix_phx_gen_auth.html)
> generates a complete solution, including registration and password resets. Guardian is most useful when you also
> authenticate APIs, mobile clients or other services with tokens.

Start with a new application:

```sh
$ mix phx.new auth_me
$ cd auth_me
```

## Add the dependencies

```elixir
# mix.exs

defp deps do
  [
    {:guardian, "~> 2.6"},
    {:argon2_elixir, "~> 5.0"},
    # ...
  ]
end
```

Then run `mix deps.get`.

## Create the user

If you already have users and a way to check their credentials, skip to [the implementation module](#create-the-implementation-module).

```sh
$ mix phx.gen.schema Accounts.User users username:string:unique password_hash:string:redact
```

Edit the generated schema so that it accepts a plain password and stores only the hash:

```elixir
# lib/auth_me/accounts/user.ex

defmodule AuthMe.Accounts.User do
  use Ecto.Schema

  import Ecto.Changeset

  schema "users" do
    field :username, :string
    field :password, :string, virtual: true, redact: true
    field :password_hash, :string, redact: true

    timestamps(type: :utc_datetime)
  end

  def changeset(user, attrs) do
    user
    |> cast(attrs, [:username, :password])
    |> validate_required([:username, :password])
    |> validate_length(:password, min: 12, max: 128)
    |> unique_constraint(:username)
    |> put_password_hash()
  end

  defp put_password_hash(%Ecto.Changeset{valid?: true, changes: %{password: password}} = changeset) do
    changeset
    |> put_change(:password_hash, Argon2.hash_pwd_salt(password))
    |> delete_change(:password)
  end

  defp put_password_hash(changeset), do: changeset
end
```

Add a context to create, find and authenticate users:

```elixir
# lib/auth_me/accounts.ex

defmodule AuthMe.Accounts do
  alias AuthMe.Accounts.User
  alias AuthMe.Repo

  def get_user(id), do: Repo.get(User, id)

  def create_user(attrs) do
    %User{}
    |> User.changeset(attrs)
    |> Repo.insert()
  end

  def authenticate_user(username, password) do
    user = Repo.get_by(User, username: username)

    cond do
      user && Argon2.verify_pass(password, user.password_hash) ->
        {:ok, user}

      user ->
        {:error, :invalid_credentials}

      true ->
        # Take as long as a real check, so response times don't reveal which usernames exist.
        Argon2.no_user_verify()
        {:error, :invalid_credentials}
    end
  end
end
```

Then create the database and the table:

```sh
$ mix ecto.create
$ mix ecto.migrate
```

## Create the implementation module

Guardian works through an [implementation module](introduction-implementation.html) in your application. It holds your configuration and tells Guardian how to turn a user into a token and back.

```elixir
# lib/auth_me/guardian.ex

defmodule AuthMe.Guardian do
  use Guardian, otp_app: :auth_me

  alias AuthMe.Accounts
  alias AuthMe.Accounts.User

  @impl Guardian
  def subject_for_token(%User{id: id}, _claims), do: {:ok, to_string(id)}
  def subject_for_token(_resource, _claims), do: {:error, :unknown_resource}

  @impl Guardian
  def resource_from_claims(%{"sub" => id}) do
    case Accounts.get_user(id) do
      nil -> {:error, :user_not_found}
      user -> {:ok, user}
    end
  end

  def resource_from_claims(_claims), do: {:error, :missing_subject}
end
```

These two functions are the inverse of each other. `subject_for_token/2` returns the value stored in the token's `sub` claim, and `resource_from_claims/1` uses it to find the user again. See [the other callbacks](Guardian.html#callbacks) for everything else you can customize.

## Configure Guardian

Add the settings that are the same in every environment, above the `import_config` line:

```elixir
# config/config.exs

config :auth_me, AuthMe.Guardian,
  issuer: "auth_me",
  verify_token_type: true
```

With `verify_token_type`, the plugs that look for a token accept only access tokens unless you tell them otherwise.

Tokens are signed with a secret key. Anyone who has it can sign in as any user, so use a different one in each environment and keep the production key out of version control. Generate one for development and another for tests:

```sh
$ mix guardian.gen.secret
```

```elixir
# config/dev.exs and config/test.exs

config :auth_me, AuthMe.Guardian, secret_key: "the generated secret"
```

In production, read it from the environment when the application starts:

```elixir
# config/runtime.exs, inside `if config_env() == :prod do`

config :auth_me, AuthMe.Guardian, secret_key: System.fetch_env!("GUARDIAN_SECRET_KEY")
```

## Create the pipeline

A [Guardian pipeline](plug-pipelines.html) tells the plugs after it which implementation module and error handler to use. This one looks for a token in the session and loads its user. It lets the request through if there isn't one, so it also suits public pages.

```elixir
# lib/auth_me_web/auth_pipeline.ex

defmodule AuthMeWeb.AuthPipeline do
  use Guardian.Plug.Pipeline,
    otp_app: :auth_me,
    module: AuthMe.Guardian,
    error_handler: AuthMeWeb.AuthErrorHandler

  plug Guardian.Plug.VerifySession
  plug Guardian.Plug.LoadResource, allow_blank: true
end
```

The error handler runs when a token is invalid, or when a page needs a user and there isn't one:

```elixir
# lib/auth_me_web/auth_error_handler.ex

defmodule AuthMeWeb.AuthErrorHandler do
  use AuthMeWeb, :controller

  @behaviour Guardian.Plug.ErrorHandler

  @impl Guardian.Plug.ErrorHandler
  def auth_error(conn, {_type, _reason}, _opts) do
    conn
    |> AuthMe.Guardian.Plug.sign_out()
    |> put_flash(:error, "Please log in to continue.")
    |> redirect(to: ~p"/login")
  end
end
```

Signing out first matters. An expired token would otherwise stay in the session, and the login page, which uses the same pipeline, would redirect to itself forever.

## Add the login page

```elixir
# lib/auth_me_web/controllers/session_controller.ex

defmodule AuthMeWeb.SessionController do
  use AuthMeWeb, :controller

  alias AuthMe.Accounts

  def new(conn, _params) do
    if AuthMe.Guardian.Plug.current_resource(conn) do
      redirect(conn, to: ~p"/protected")
    else
      render(conn, :new, form: Phoenix.Component.to_form(%{}, as: :user))
    end
  end

  def create(conn, %{"user" => %{"username" => username, "password" => password}}) do
    case Accounts.authenticate_user(username, password) do
      {:ok, user} ->
        conn
        |> AuthMe.Guardian.Plug.sign_in(user)
        |> put_flash(:info, "Welcome back!")
        |> redirect(to: ~p"/protected")

      {:error, :invalid_credentials} ->
        conn
        |> put_flash(:error, "Invalid username or password.")
        |> render(:new, form: Phoenix.Component.to_form(%{"username" => username}, as: :user))
    end
  end

  def delete(conn, _params) do
    conn
    |> AuthMe.Guardian.Plug.sign_out()
    |> redirect(to: ~p"/login")
  end
end
```

`AuthMe.Guardian.Plug` is generated by `use Guardian`. Its `sign_in/2` creates a token, stores it in the session and renews the session ID. Use its full name: with `alias AuthMe.Guardian`, `Guardian.Plug` would no longer mean Guardian's own module.

```elixir
# lib/auth_me_web/controllers/session_html.ex

defmodule AuthMeWeb.SessionHTML do
  use AuthMeWeb, :html

  embed_templates "session_html/*"
end
```

```heex
<%!-- lib/auth_me_web/controllers/session_html/new.html.heex --%>

<Layouts.app flash={@flash}>
  <h1>Log in</h1>

  <.form for={@form} action={~p"/login"}>
    <.input field={@form[:username]} label="Username" autocomplete="username" required />
    <.input
      field={@form[:password]}
      type="password"
      label="Password"
      autocomplete="current-password"
      required
    />
    <.button>Log in</.button>
  </.form>
</Layouts.app>
```

## Add a protected page

```elixir
# lib/auth_me_web/controllers/page_controller.ex

defmodule AuthMeWeb.PageController do
  use AuthMeWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end

  def protected(conn, _params) do
    render(conn, :protected, current_user: AuthMe.Guardian.Plug.current_resource(conn))
  end
end
```

```heex
<%!-- lib/auth_me_web/controllers/page_html/protected.html.heex --%>

<Layouts.app flash={@flash}>
  <h1>Protected page</h1>
  <p>You're logged in as {@current_user.username}.</p>
  <.link href={~p"/logout"} method="delete">Log out</.link>
</Layouts.app>
```

## Add the routes

```elixir
# lib/auth_me_web/router.ex

defmodule AuthMeWeb.Router do
  use AuthMeWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AuthMeWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  # Finds the logged in user, if there is one.
  pipeline :auth do
    plug AuthMeWeb.AuthPipeline
  end

  # Stops the request unless there is a logged in user who still exists.
  pipeline :ensure_auth do
    plug Guardian.Plug.EnsureAuthenticated
    plug Guardian.Plug.LoadResource
  end

  scope "/", AuthMeWeb do
    pipe_through [:browser, :auth]

    get "/", PageController, :home
    get "/login", SessionController, :new
    post "/login", SessionController, :create
    delete "/logout", SessionController, :delete
  end

  scope "/", AuthMeWeb do
    pipe_through [:browser, :auth, :ensure_auth]

    get "/protected", PageController, :protected
  end
end
```

`:ensure_auth` must come after `:auth`, which verifies the token. `EnsureAuthenticated` checks only that there is a valid token. The user may have been deleted since it was issued, so `LoadResource` runs again without `allow_blank`, and fails if the user can't be found.

## Try it out

Create a user in `iex -S mix`:

```elixir
iex> AuthMe.Accounts.create_user(%{username: "me", password: "correct horse battery"})
```

Start the server with `mix phx.server`, then:

1. Visit [localhost:4000/protected](http://localhost:4000/protected). You're sent to the login page.
2. Log in as `me`. You're sent to the protected page.
3. Log out, and the protected page is out of reach again.

## Next steps

* [Pipelines](plug-pipelines.html): different error handlers and rules for different parts of your application
* [Plug](plug-start.html): authenticating an API with a header, and refresh tokens
* [Phoenix](phoenix-start.html): LiveView, channels and tests
* [Permissions](permissions-start.html): limiting what a token can be used for

Logging out removes the token from the session but doesn't invalidate it. Tokens last four weeks by default. Shorten that with the `ttl` setting, or use [`guardian_db`](https://hexdocs.pm/guardian_db) if you need to revoke tokens.
