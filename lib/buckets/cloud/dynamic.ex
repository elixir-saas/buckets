defmodule Buckets.Cloud.Dynamic do
  @moduledoc """
  Dynamic configuration management for Cloud modules.

  This module provides functions for managing runtime configuration changes,
  allowing Cloud modules to switch between different adapters and configurations
  on a per-process basis, similar to Ecto's dynamic repository functionality.

  ## Usage

  These functions are automatically available on Cloud modules that use
  `Buckets.Cloud`. You typically don't need to call this module directly.

  ### Process-Local Configuration

      MyApp.Cloud.put_dynamic_config([
        adapter: Buckets.Adapters.GCS,
        bucket: "tenant-bucket",
        service_account_credentials: credentials
      ])

  ### Scoped Configuration

      MyApp.Cloud.with_config(config, fn ->
        MyApp.Cloud.insert("file.pdf")
      end)
  """

  require Logger

  @doc """
  Gets the current configuration for the given cloud module.

  Checks the process dictionary first for dynamic config, falls back to static config.
  """
  def config(cloud_module, otp_app) do
    # Check process dictionary first for dynamic config (like Ecto.Repo)
    case Process.get({cloud_module, :dynamic_config}) do
      nil ->
        # Use static config from application environment
        static_config(cloud_module, otp_app)

      dynamic_config ->
        # Dynamic config is already validated when stored
        dynamic_config
    end
  end

  @doc """
  Sets dynamic configuration for the current process.

  This configuration will be used for all subsequent operations in this process
  until changed or deleted.
  """
  def put_dynamic_config(cloud_module, config) when is_list(config) do
    validated_config = validate_config(config)
    Process.put({cloud_module, :dynamic_config}, validated_config)
    :ok
  end

  @doc """
  Executes a function with a specific configuration.

  The configuration is only active during the execution of the function.
  Previous configuration is restored afterwards.
  """
  def with_config(cloud_module, config, fun) when is_list(config) and is_function(fun, 0) do
    # Store previous config (if any)
    previous_config = Process.get({cloud_module, :dynamic_config})

    # Set the dynamic config
    put_dynamic_config(cloud_module, config)

    try do
      # Execute the function
      fun.()
    after
      # Always restore previous config
      case previous_config do
        nil -> Process.delete({cloud_module, :dynamic_config})
        config -> Process.put({cloud_module, :dynamic_config}, config)
      end
    end
  end

  ## Private

  defp static_config(cloud_module, otp_app) do
    config =
      case Application.fetch_env(otp_app, cloud_module) do
        {:ok, config} ->
          config

        :error ->
          # Default to Volume adapter with sensible defaults
          Logger.warning("""
          No configuration found for #{inspect(cloud_module)} in application #{inspect(otp_app)}.
          Using default Volume adapter configuration.

          To configure your cloud module, add the following to your config:

              config #{inspect(otp_app)}, #{inspect(cloud_module)},
                adapter: Buckets.Adapters.Volume,
                bucket: "tmp/buckets_volume",
                base_url: "http://localhost:4000"
          """)

          [
            adapter: Buckets.Adapters.Volume,
            bucket: "tmp/buckets_volume",
            base_url: "http://localhost:4000"
          ]
      end

    validate_config(config)
  end

  defp validate_config(config) do
    adapter =
      config[:adapter] ||
        raise "Cloud config must always include an :adapter value."

    case adapter.validate_config(config) do
      {:ok, validated_config} ->
        validated_config

      {:error, invalid_keys} ->
        raise "Invalid or missing keys in cloud config: #{inspect(invalid_keys)}"
    end
  end
end
