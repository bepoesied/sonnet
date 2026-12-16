defmodule SonnetWeb.Router do
  use SonnetWeb, :router

  import SonnetWeb.UserAuth
  import Oban.Web.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SonnetWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :fetch_session
    plug :fetch_current_scope_for_user
    plug :protect_from_forgery_when_using_cookie
    plug :put_secure_browser_headers
  end

  scope "/", SonnetWeb do
    pipe_through :browser

    get "/", PageController, :home
    get "/health", HealthCheckController, :index
  end

  # API routes
  scope "/api", SonnetWeb.API do
    pipe_through [:api]

    post "/auth/mobile/exchange", AuthController, :mobile_exchange
    post "/auth/token-refresh", AuthController, :refresh
    post "/auth/logout", AuthController, :delete
  end

  scope "/api", SonnetWeb.API do
    pipe_through [:api, :require_authenticated_api_user]

    get "/me", MeController, :show
    get "/books", BookController, :index
    get "/books/:id", BookController, :show
    get "/books/:id/progress", BookController, :progress
    put "/books/:id/progress", BookController, :update_progress
    put "/books/:id/complete", BookController, :complete
    put "/books/:id/incomplete", BookController, :incomplete
    get "/collections", CollectionController, :index
    get "/collections/:id", CollectionController, :show
    put "/collections/:id/complete", CollectionController, :complete
    put "/collections/:id/incomplete", CollectionController, :incomplete
  end

  if Application.compile_env(:sonnet, :dev_routes) do
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SonnetWeb.Telemetry
    end
  end

  # Admin-only routes (declared before /library/collections/:id so /new matches first)
  scope "/", SonnetWeb do
    pipe_through [:browser, :require_authenticated_user, :require_admin_user]

    live_session :require_admin,
      on_mount: [
        {SonnetWeb.UserAuth, :require_authenticated},
        {SonnetWeb.UserAuth, :require_admin}
      ] do
      live "/library/books/:id/edit", BookLive.Edit, :edit
      live "/library/books/:id/match", BookLive.Match, :match
      live "/library/collections/new", CollectionLive.Form, :new
      live "/library/collections/:id/edit", CollectionLive.Form, :edit
      live "/upload", UploadLive, :single
      live "/upload/chapters", UploadLive, :multi
      live "/upload/s3", UploadLive, :bulk
    end

    oban_dashboard("/oban",
      on_mount: [
        {SonnetWeb.UserAuth, :require_authenticated},
        {SonnetWeb.UserAuth, :require_admin}
      ]
    )
  end

  # Authenticated routes
  scope "/", SonnetWeb do
    pipe_through [:browser, :require_authenticated_user]

    get "/player/:book_id", PlayerController, :show

    live_session :require_authenticated_user,
      on_mount: [{SonnetWeb.UserAuth, :require_authenticated}] do
      live "/library", LibraryLive, :index
      live "/library/collections/:id", CollectionLive.Show, :show
    end
  end

  scope "/auth", SonnetWeb do
    pipe_through [:browser]

    get "/authorize", AuthController, :authorize
    get "/mobile/authorize", AuthController, :mobile_authorize
    get "/callback", AuthController, :callback
    post "/callback", AuthController, :callback
    delete "/logout", AuthController, :delete
  end
end
