module AdminAuthorization
  extend ActiveSupport::Concern

  # Single source of truth for admin access: controllers and route constraints
  # (for example Sidekiq::Web) must agree on what an authenticated admin is.
  def self.allowed?(session)
    Auth.configured? &&
      session[:hashed_id].present? &&
      session[:hashed_id] == Setting.admin_hashed_password
  end

  included do
    before_action :require_admin
  end

  private

  def require_admin
    return if admin?
    # First run: no password exists yet, so send the visitor to the setup form
    # instead of rendering a login form that cannot succeed.
    return redirect_to setup_path unless Auth.configured?
    # Password verified, but the optional TOTP challenge is still pending.
    return redirect_to two_factor_path if session[:pending_2fa].present?

    render '/sessions/new'
  end
end
