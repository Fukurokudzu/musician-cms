require 'rails_helper'

RSpec.describe 'First-run admin setup', type: :feature do
  before { reset_admin_credentials! }

  scenario 'visiting the sign-in page shows the setup form' do
    visit sign_in_path

    expect(page).to have_content('Set up your admin account')
    expect(page).to have_field('admin_password_confirmation')
  end

  scenario 'creating the account signs the admin in' do
    visit sign_in_path
    fill_in 'admin_email', with: 'owner@example.com'
    fill_in 'admin_password', with: 'long_enough_password'
    fill_in 'admin_password_confirmation', with: 'long_enough_password'
    click_on 'Create account'

    expect(page).to have_content('Security')
    expect(page).not_to have_field('admin_password')
  end
end
