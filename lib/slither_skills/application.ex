defmodule SlitherSkills.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {Registry, keys: :unique, name: SlitherSkills.SnakeArena.Registry},
      {Registry, keys: :unique, name: SlitherSkills.SnakeArena.PlayerRegistry},
      SlitherSkills.SnakeArena.GameSupervisor,
      SlitherSkillsWeb.Telemetry,
      {DNSCluster, query: Application.get_env(:slither_skills, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: SlitherSkills.PubSub},
      # Start a worker by calling: SlitherSkills.Worker.start_link(arg)
      # {SlitherSkills.Worker, arg},
      # Start to serve requests, typically the last entry
      SlitherSkillsWeb.Endpoint
    ]

    children =
      if Application.get_env(:slither_skills, :start_repo, true) do
        [SlitherSkills.Repo | children]
      else
        children
      end

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: SlitherSkills.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    SlitherSkillsWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
