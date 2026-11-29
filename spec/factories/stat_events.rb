FactoryBot.define do
  factory :stat_event do
    kind { 'play' }
    association :release
    track { nil }
    user_agent { 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36' }
    is_bot { false }

    trait :play do
      kind { 'play' }
    end

    trait :download do
      kind { 'download' }
    end

    trait :bot do
      user_agent { 'Googlebot/2.1 (+http://www.google.com/bot.html)' }
      is_bot { true }
    end
  end
end
