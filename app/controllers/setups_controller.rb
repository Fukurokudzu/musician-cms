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
    flash.now[:error] = auth_error_message(e, scope: 'setup.errors')
    render :new, status: :unprocessable_entity
  end
end
