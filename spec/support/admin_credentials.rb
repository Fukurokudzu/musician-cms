module AdminCredentials
  DEFAULT_EMAIL = 'admin@admin'.freeze
  DEFAULT_PASSWORD = 'admin'.freeze

  # Puts the app back into the first-run state (no admin password).
  def reset_admin_credentials!
    Setting.admin_hashed_password = nil
    Setting.totp_enabled = false
    Setting.totp_secret = ''
    Setting.totp_recovery_codes = ''
    Setting.clear_cache
  end

  def sign_in_admin!(password: DEFAULT_PASSWORD)
    post sessions_path, params: { admin_email: Setting.admin_email, admin_password: password }
  end
end

RSpec.configure do |config|
  config.include AdminCredentials

  # The app no longer ships default credentials, but most existing specs use
  # the familiar admin/admin pair. Configure it explicitly before each example;
  # first-run specs call reset_admin_credentials! to get the unconfigured state.
  config.before(:each) do
    Setting.admin_email = AdminCredentials::DEFAULT_EMAIL
    Setting.admin_hashed_password = BCrypt::Password.create(AdminCredentials::DEFAULT_PASSWORD).to_s
    Setting.totp_enabled = false
    Setting.totp_secret = ''
    Setting.totp_recovery_codes = ''
    Setting.clear_cache
  end
end
