ENV["RAILS_ENV"] = "test"

# Opt-in line + branch coverage. Off by default (no overhead on normal runs);
# enable with COVERAGE=1 bin/rails test. CI sets it on both the unit and system
# steps and uploads the merged report to Codecov.
if ENV["COVERAGE"]
  require "simplecov"
  require "simplecov-cobertura"
  SimpleCov.start "rails" do
    enable_coverage :branch
    # Distinct per run (unit vs system in CI) so the two results merge in
    # .resultset.json instead of overwriting each other.
    command_name ENV.fetch("COVERAGE_COMMAND", "test")
    # CI runs the suites in separate steps; widen the window so the later run
    # still merges the earlier run's results.
    merge_timeout 3600
    formatter SimpleCov::Formatter::MultiFormatter.new([
      SimpleCov::Formatter::HTMLFormatter,
      SimpleCov::Formatter::CoberturaFormatter
    ])
  end
end

require File.expand_path("../../config/environment", __FILE__)
require "rails/test_help"

# System testing with Capybara
require "capybara/rails"
require "capybara/minitest"
require "capybara/cuprite"

# Configure better waiting behavior
Capybara.default_max_wait_time = 10
Capybara.ignore_hidden_elements = true

# Automatically apply migrations to test database
ActiveRecord::Migration.maintain_test_schema!

# `rails test` doesn't run test:prepare, so build the dartsass CSS here when
# missing or stale — system tests need it for Capybara visibility semantics.
compiled_css = Rails.root.join("app/assets/builds/application.css")
scss_sources = Rails.root.glob("app/assets/stylesheets/**/*.scss")
if !compiled_css.exist? || compiled_css.mtime < scss_sources.map { |f| File.mtime(f) }.max
  system("bin/rails dartsass:build", exception: true, chdir: Rails.root.to_s)
end

Dir[File.expand_path("support/**/*.rb", __dir__)].each { |f| require f }

class ActiveSupport::TestCase
  parallelize(workers: :number_of_processors)

  # Setup all fixtures in test/fixtures/*.(yml|csv) for all tests in alphabetical order.
  #
  # Note: You'll currently still have to declare fixtures explicitly in integration tests
  # -- they do not yet inherit this setting
  fixtures :all

  include DocumentFactories

  # Make sure no test accidentally talks to the live VIES SOAP endpoint.
  # Tests that exercise the verifier must set their own lookup_strategy.
  setup do
    ViesVerifier.lookup_strategy = ->(*) { raise "VIES called without stub" } if defined?(ViesVerifier)
  end
end

module TestAuthHelpers
  extend ActiveSupport::Concern

  class_methods do
    def skip_default_signin!
      self._skip_default_signin = true
    end
  end

  included do
    class_attribute :_skip_default_signin, default: false

    setup do
      sign_in_as(users(:alice)) unless self.class._skip_default_signin
    end
  end

  def sign_in_as(user, request_obj = nil)
    request_obj ||= Struct.new(:remote_ip, :user_agent).new("127.0.0.1", "test")
    session_record, plaintext = UserSession.create_for!(user: user, request: request_obj)
    if is_a?(ActionDispatch::SystemTestCase)
      visit "/" if page.current_url.blank? || page.current_url == "about:blank"
      page.driver.current_page.cookies.set(
        name: ApplicationController::AUTH_COOKIE.to_s,
        value: plaintext,
        domain: URI(page.current_url).host,
        path: "/"
      )
    else
      cookies[ApplicationController::AUTH_COOKIE] = plaintext
    end
    session_record
  end
end

class ActionDispatch::IntegrationTest
  include TestAuthHelpers

  def assert_valid_pdf_response
    assert_equal "application/pdf", response.media_type
    assert response.body.start_with?("%PDF"), "Response should be a valid PDF file"
  end
end

class ActionDispatch::SystemTestCase
  include TestAuthHelpers
end
