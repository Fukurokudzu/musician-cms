# Login-time TOTP challenge. The password step (SessionsController) only
# stores a pending hash in the session; the real admin session is created here
# after a valid authenticator or recovery code.
class TwoFactorController < ApplicationController
  PENDING_TTL = 5.minutes
  MAX_ATTEMPTS = 5

  def new
    return redirect_to(admin_path) if admin?
    return redirect_to(sign_in_path) unless pending_challenge?

    @attempts = session[:two_factor_attempts].to_i
  end

  def create
    return redirect_to(admin_path) if admin?
    return redirect_to(sign_in_path) unless pending_challenge?

    if verify_code(params[:code].to_s)
      complete_sign_in!
      redirect_to admin_path
    else
      register_failure!
      return redirect_to(sign_in_path) if session[:pending_2fa].blank?

      flash.now[:error] = t('two_factor.invalid_code', default: 'Invalid authentication code')
      @attempts = session[:two_factor_attempts].to_i
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    clear_pending!
    redirect_to sign_in_path
  end

  private

  def pending_challenge?
    pending = session[:pending_2fa]
    return false if pending.blank?
    return false if pending['hashed_id'] != Setting.admin_hashed_password

    at = pending['at'].to_i
    return false if at.zero? || Time.current.to_i - at > PENDING_TTL.to_i

    true
  end

  def verify_code(code)
    return false if code.blank?
    return true if TwoFactor.verify_current(code)

    if TwoFactor.consume_recovery_code(code)
      session[:two_factor_recovery_used] = true
      true
    else
      false
    end
  end

  def complete_sign_in!
    session[:hashed_id] = session[:pending_2fa]['hashed_id']

    if session.delete(:two_factor_recovery_used)
      AuditLogger.log(action: 'auth.recovery_code_used', actor: Setting.admin_email, request:)
    end
    # One sign-in event, marked as 2FA so the audit trail keeps the detail
    # without listing the same login twice in "Recent sign-ins".
    AuditLogger.log(action: 'auth.sign_in', actor: Setting.admin_email, request:,
                    metadata: { two_factor: true })
    clear_pending!
  end

  def register_failure!
    attempts = session[:two_factor_attempts].to_i + 1
    AuditLogger.log(action: 'auth.two_factor_failed', actor: Setting.admin_email, request:,
                    metadata: { attempts: })
    session[:two_factor_attempts] = attempts
    return if attempts < MAX_ATTEMPTS

    clear_pending!
    flash[:error] = t('two_factor.too_many_attempts', default: 'Too many attempts. Please sign in again.')
  end

  def clear_pending!
    session.delete(:pending_2fa)
    session.delete(:two_factor_attempts)
    session.delete(:two_factor_recovery_used)
  end
end
