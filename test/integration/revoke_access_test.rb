# frozen_string_literal: true

require "open3"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class RevokeAccessTest < Minitest::Test
  def setup
    @leaving = User.create(login: "Leaving", github_id: 1)
    @staying = User.create(login: "staying", github_id: 2)
    @page = Page.create(title: "Rates", author: @leaving)
    @bot, = BotCredential.issue(page: @page, owner: @leaving, name: "rates\e[2J")
    # A bot can be named like someone else
    @other_bot, = BotCredential.issue(page: @page, owner: @staying, name: "leaving")
  end

  def teardown
    BotCredential.where(page_id: @page.id).delete
    @page.destroy
    User.where(owner_id: [@leaving.id, @staying.id]).delete
    [@leaving, @staying].each(&:destroy)
  end

  def revoke_access(*args)
    output, status = Open3.capture2e("bin/revoke-access", *args)
    [output, status.success?]
  end

  def test_revokes_sessions_and_bots_of_one_user
    began = Time.now

    output, success = revoke_access("leaving")

    assert success, output
    assert_includes output, "Ended the sessions of Leaving\n"
    assert_includes output, %(Revoked "rates\\e[2J" (via Leaving) on /rates\n)
    assert_nil User.in_session(@leaving.id, began)
    refute_nil @bot.reload.revoked_on

    assert_equal @staying, User.in_session(@staying.id, began)
    assert_nil @other_bot.reload.revoked_on
  end

  def test_github_id
    began = Time.now

    output, success = revoke_access("id:1")

    assert success, output
    assert_includes output, "Ended the sessions of Leaving\n"
    assert_nil User.in_session(@leaving.id, began)
    assert_equal @staying, User.in_session(@staying.id, began)
  end

  def test_revokes_nothing_when_several_users_match
    @staying.update(login: "leaving", last_login: Time.new(2026, 12, 24, 12))

    output, success = revoke_access("leaving")

    refute success
    assert_includes output, "id:1, last logged in never\nid:2, last logged in 2026-12-24\n"
    [@leaving, @staying].each { |user| assert_nil user.reload.sessions_valid_after }
    [@bot, @other_bot].each { |bot| assert_nil bot.reload.revoked_on }
  end

  def test_unknown_user
    output, success = revoke_access("stranger")

    refute success
    assert_includes output, "Nobody has logged in as stranger"
  end

  def test_lists_active_bots
    @bot.revoke!
    @other_bot.update(last_used_on: Time.new(2026, 12, 24, 12))

    output, success = revoke_access

    assert success, output
    assert_includes output, %("leaving" (via staying) on /rates, last used 2026-12-24\n)
    refute_includes output, "Leaving"
    assert_nil @leaving.reload.sessions_valid_after
  end
end
