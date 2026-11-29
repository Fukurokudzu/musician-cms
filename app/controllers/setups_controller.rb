class SetupsController < ApplicationController
  def new
    redirect_to sign_in_path if Auth.configured?
  end

  def create
    if Auth.configured?
      redirect_to sign_in_path
      return
    end

    hashed_id = Auth.setup!(
      email: params[:admin_email],
      password: params[:admin_password],
      password_confirmation: params[:admin_password_confirmation]
    )

    session[:hashed_id] = hashed_id
    AuditLogger.log(action: 'auth.setup_completed', actor: Setting.admin_email, request:)
    flash[:success] = t('setup.completed', default: 'Admin account created')
    redirect_to admin_path
  rescue Auth::Error => e
    flash.now[:error] = setup_error_message(e)
    render :new, status: :unprocessable_entity
  end

  private

  def setup_error_message(error)
    case error
    when Auth::EmailRequired
      t('setup.errors.email_required', default: 'Email is required')
    when Auth::InvalidEmail
      t('setup.errors.email_invalid', default: 'Email is invalid')
    when Auth::PasswordTooShort
      t('setup.errors.password_too_short', min: Auth::MIN_PASSWORD_LENGTH,
                                           default: "Password must be at least #{Auth::MIN_PASSWORD_LENGTH} characters")
    when Auth::PasswordMismatch
      t('setup.errors.password_mismatch', default: 'Passwords do not match')
    else
      error.message
    end
  end
end
