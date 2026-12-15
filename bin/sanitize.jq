# jq module: strict validation and sanitizing of collector items (untrusted third-party text).
# Used by collect.sh (before saving) and show-hook.sh (again before printing).

# Strip control/format chars (newlines, ANSI escapes, bidi), collapse whitespace, cap length.
def clean(n): (. // "") | tostring | gsub("[\\p{Cc}\\p{Cf}<>]"; " ") | gsub("\\s+"; " ") | .[0:n];

# Normalize one item, or emit nothing if it fails the schema.
def normalize:
  select(type == "object")
  | select((.id | type) == "string" and (.id | test("^(slack|jira|teams|collector):[A-Za-z0-9:._-]{1,200}$")))
  | select(.source == "slack" or .source == "jira" or .source == "teams")
  | select(.urgency == "high" or .urgency == "normal" or .urgency == "low")
  | {
      id, source, urgency,
      ref:  (.ref  | clean(80)),
      from: (.from | clean(80)),
      ts:   (.ts   | clean(30)),
      gist: (.gist | clean(400)),
      ask:  (.ask  | clean(200)),
      url:  (if ((.url | type) == "string") and (.url | test("^https://(teams\\.microsoft\\.com|[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.(slack\\.com|atlassian\\.net))/[A-Za-z0-9._~:/?#@!$&()*+,;=%-]*$"))
             then .url else "" end)
    };
