# frozen_string_literal: true

# Raised when the acting person may not grant a team or position that carries
# the Admin or Tech Ninja permission (PersonTeam, PersonPosition).
class AuthorizationError < StandardError; end
