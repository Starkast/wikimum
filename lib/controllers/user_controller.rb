# frozen_string_literal: true

class UserController < BaseController
  before do
    redirect '/' unless logged_in?
  end

  get '/' do
    @user = current_user
    haml :show
  end
end
