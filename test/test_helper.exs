ExUnit.start(exclude: [:live])

# Only start auth server for cloud using GCS adapter. The cloud is only
# configured when GCS credentials are present (see config/test.exs).
if Application.get_env(:buckets, TestCloud.GCS) do
  {:ok, _pid} = TestCloud.GCS.start_link()
end
