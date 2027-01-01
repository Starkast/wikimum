# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../integration_test_helper"

class UserTest < Minitest::Test
  def setup
    @user = User.create(login: "test")
  end

  def teardown
    @user.destroy
  end

  def test_logging_in_does_not_bring_back_sessions_that_end_meanwhile
    @user.update(github_id: 4711)
    user = @user
    user_info = { id: 4711, login: "renamed" }
    # It's read when the user has been loaded, but not saved
    user_info.define_singleton_method(:fetch) do |key, *default|
      User[user.id].end_sessions if key == :login
      super(key, *default)
    end

    Authorize.create_or_update_user(user_info)

    assert_equal "renamed", @user.reload.login
    refute_nil @user.sessions_valid_after
  end

  def test_when_sessions_ended_does_not_depend_on_the_time_zone
    ClimateControl.modify(TZ: "America/New_York") { @user.end_sessions }

    ClimateControl.modify(TZ: "Europe/Stockholm") do
      assert_nil User.in_session(@user.id, Time.now - 60)
      refute_nil User.in_session(@user.id, Time.now + 60)
    end
  end
end
