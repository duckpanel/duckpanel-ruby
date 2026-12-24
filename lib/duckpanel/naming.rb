# frozen_string_literal: true

# Route names for grouping screens across resource IDs.
module Duckpanel
  ROUTE_ID = /
    \A(?:
      [0-9]+ |
      [0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12} |
      (?=.*[0-9])(?:[0-9A-Fa-f]{12,}|[A-Za-z0-9_-]{16,})
    )\z
  /x
  private_constant :ROUTE_ID

  def self.route_name(route)
    path = route.to_s.sub(/[?#].*/m, '')
    return '/' if path.empty?

    path.split('/', -1).map { |part| ROUTE_ID.match?(part) ? '*' : part }.join('/')
  end
end
