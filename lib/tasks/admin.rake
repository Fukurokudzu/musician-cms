namespace :admin do
  desc 'Set the admin password (also completes first-run setup). ' \
       'Usage: rails admin:set_password[new_pass] (or omit the arg to be prompted)'
  task :set_password, [:password] => :environment do |_task, args|
    password = args[:password] || ENV['ADMIN_PASSWORD']

    if password.blank?
      abort 'Not a terminal, pass the password as an argument or via ADMIN_PASSWORD' unless $stdin.tty?

      require 'io/console'
      print 'New admin password: '
      password = $stdin.noecho(&:gets).to_s.chomp
      puts
    end

    Auth.change_password!(password)
    puts 'Admin password updated'
  rescue Auth::Error => e
    abort e.message
  end

  desc 'Clear the admin password and 2FA settings so the first-run setup form is shown again'
  task reset: :environment do
    Setting.admin_hashed_password = nil
    Setting.totp_enabled = false
    Setting.totp_secret = ''
    Setting.totp_recovery_codes = ''
    Setting.clear_cache
    puts 'Admin credentials cleared; open /sign_in to set up a new account'
  end

  desc 'Disable two-factor authentication for the admin account (recovery for a lost authenticator)'
  task disable_2fa: :environment do
    TwoFactor.disable!
    puts 'Two-factor authentication disabled'
  end
end
