# frozen_string_literal: true

class UserController < BaseController
  before do
    redirect '/' unless logged_in?
  end

  get '/' do
    @user = User[session.fetch(:user_id)] || User.new
    haml :show
  end
end
