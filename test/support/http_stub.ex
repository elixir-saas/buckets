defmodule Buckets.HTTPStub do
  @moduledoc false

  @doc """
  Sends all requests made with Req to `plug` until the test ends.

  The default options of Req are global, so the tests using this must not be async.
  """
  def stub(plug) do
    default_options = Req.default_options()
    Req.default_options(plug: plug)
    ExUnit.Callbacks.on_exit(fn -> Req.default_options(default_options) end)
  end
end
