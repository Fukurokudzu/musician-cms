class SessionsController < ApplicationController
  def new
    redirect_to setup_path unless Auth.configured?
  end

  def create
    unless Auth.configured?
      redirect_to setup_path
      return
    end

    auth = Auth.new(allowed_params[:admin_email], allowed_params[:admin_password])
    if auth.hashed_id
      start_admin_session(auth.hashed_id)
    else
      attempted_email = allowed_params[:admin_email].to_s.truncate(255)
      AuditLogger.log(action: 'auth.sign_in_failed', actor: attempted_email.presence || 'unknown',
                      metadata: { email: attempted_email }, request:)
      show_flash(t('flash.alert.login'))
    end
  end

  def destroy
    AuditLogger.log(action: 'auth.sign_out', actor: Setting.admin_email, request:)
    session[:hashed_id] = nil
    session.delete(:pending_2fa)
    session.delete(:two_factor_attempts)
    redirect_to(controller: :main, action: :index)
  end

  private

  # With 2FA enabled the password step only opens a short-lived challenge; the
  # admin session is created after TwoFactorController verifies the code.
  def start_admin_session(hashed_id)
    if TwoFactor.enabled?
      session[:pending_2fa] = { 'hashed_id' => hashed_id, 'at' => Time.current.to_i }
      session[:two_factor_attempts] = 0
      redirect_to two_factor_path
    else
      session[:hashed_id] = hashed_id
      AuditLogger.log(action: 'auth.sign_in', actor: Setting.admin_email, request:)
      redirect_to(controller: :admin)
    end
  end

  def allowed_params
    params.permit(:admin_email, :admin_password, :authenticity_token, :commit)
  end
end
