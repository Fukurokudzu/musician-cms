class AddBotTrackingToStatEvents < ActiveRecord::Migration[8.1]
  def change
    # Historical rows have no user_agent, so they keep is_bot=false; only new
    # events can be classified as bots.
    change_table :stat_events, bulk: true do |t|
      t.text :user_agent
      t.boolean :is_bot, default: false, null: false
    end

    add_index :stat_events, :is_bot
    add_index :stat_events, %i[kind is_bot created_at]
  end
end
