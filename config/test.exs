import Config

config :logger, :level, :warning

# Credentials for live-test providers are read from the secret/ directory.
# Providers with missing credentials are left unconfigured, and their tests
# are skipped (see the `skip:` tags in the relevant test modules).
s3_secrets = fn dir ->
  with {:ok, access_key_id} <- File.read("secret/#{dir}/AWS_ACCESS_KEY_ID"),
       {:ok, secret_access_key} <- File.read("secret/#{dir}/AWS_SECRET_ACCESS_KEY") do
    [access_key_id: access_key_id, secret_access_key: secret_access_key]
  else
    _ -> nil
  end
end

# Default TestCloud - uses Volume
config :buckets, TestCloud,
  adapter: Buckets.Adapters.Volume,
  bucket: System.tmp_dir!(),
  base_url: "http://localhost:4000",
  path: "test/objects"

# Volume/Local Storage
config :buckets, TestCloud.Volume,
  adapter: Buckets.Adapters.Volume,
  bucket: System.tmp_dir!(),
  base_url: "http://localhost:4000",
  path: "test/objects"

# Google Cloud Storage
gcs_service_account_path = Path.wildcard("secret/gcs/*.json") |> List.first()

if gcs_service_account_path do
  config :buckets, TestCloud.GCS,
    adapter: Buckets.Adapters.GCS,
    bucket: "ex-buckets-test",
    path: "test/objects",
    service_account_path: gcs_service_account_path
end

# Amazon S3
if secrets = s3_secrets.("s3") do
  config :buckets,
         TestCloud.S3,
         [
           adapter: Buckets.Adapters.S3,
           region: "us-east-2",
           bucket: "ex-buckets-test",
           path: "test/objects"
         ] ++ secrets
end

# DigitalOcean Spaces
if secrets = s3_secrets.("digitalocean") do
  config :buckets,
         TestCloud.DigitalOcean,
         [
           adapter: Buckets.Adapters.S3,
           provider: :digitalocean,
           bucket: "ex-buckets-test",
           path: "test/objects"
         ] ++ secrets
end

# Cloudflare R2
if secrets = s3_secrets.("cloudflare") do
  config :buckets,
         TestCloud.Cloudflare,
         [
           adapter: Buckets.Adapters.S3,
           provider: :cloudflare,
           endpoint_url: "https://261f9f435619b5b4c8fd3bd26cac7bff.r2.cloudflarestorage.com",
           bucket: "ex-buckets-test",
           path: "test/objects"
         ] ++ secrets
end

# Fly.io Tigris
if secrets = s3_secrets.("tigris") do
  config :buckets,
         TestCloud.Tigris,
         [
           adapter: Buckets.Adapters.S3,
           provider: :tigris,
           bucket: "aged-feather-1704",
           path: "test/objects"
         ] ++ secrets
end
