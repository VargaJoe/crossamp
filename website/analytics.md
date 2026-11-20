# Optional website analytics

The static builder reads public analytics settings from the build environment.
It adds a local script and the short HU/EN cookie notice only to explicitly
configured pages. Missing or invalid settings keep measurement disabled.
`--site-only` always disables analytics, regardless of the environment.
The music player, application packages and release manifest are independent.

## Public build settings

| Variable | Meaning |
| --- | --- |
| `GA4_MEASUREMENT_ID` | GA4 web measurement ID. No fallback. |
| `GA4_APP_NAME` | Current website's event label. No fallback. |
| `GA4_LINKER_DOMAINS` | Comma-separated plain parent domain names. |
| `GA4_APP_HOSTS_JSON` | Exact destination-hostname to app-label mapping. The current host must map to the configured current app for measurement to start. |
| `CROSSAMP_ANALYTICS_PUBLIC_PAGES_JSON` | Public page metadata array: `{path, lang, title}`. Paths are `/`, `/privacy`, `/legal` or `/brand`; `lang` is `hu` or `en`. Titles must be generic and non-personal. |
| `GA4_STREAM_CONFIGURED` | Exactly `true` permits analytics after the stream's automatic measurements have been checked. |

These are public browser settings, never credentials. Configure them outside
source control. The builder emits only the listed fields, never the complete
environment. No app label, measurement ID, linker domain or analytics host
mapping has a production default in source. Physical `/en/` and `/hu/` files
support domain routing; those prefixed addresses are not measured directly.

Synthetic configuration shape:

```dotenv
GA4_MEASUREMENT_ID=G-TEST012345
GA4_APP_NAME=synthetic_player
GA4_LINKER_DOMAINS=example.test,example.org
GA4_APP_HOSTS_JSON={"player.example.test":"synthetic_player","player.example.org":"synthetic_player"}
CROSSAMP_ANALYTICS_PUBLIC_PAGES_JSON=[{"path":"/","lang":"en","title":"Player"},{"path":"/","lang":"hu","title":"Player"}]
GA4_STREAM_CONFIGURED=false
```

## Consent and page views

Basic Consent Mode v2 uses plain gtag, without a Tag Manager container.
The initial values of `analytics_storage`, `ad_storage`, `ad_user_data` and
`ad_personalization` are all `denied`. Before Accept and after an initial or
persisted Decline, the Google tag is not loaded and no collection request starts.
Accept grants only `analytics_storage`; advertising consent remains denied.
Accept and Decline have equal button styling before a choice, with a link to `/privacy`.

The choice uses `vj_analytics_consent=granted|denied` in localStorage, separately
for each origin, without expiry. The footer's Cookie preferences link reopens
the chooser and highlights the current choice. After acceptance, Decline sets
the Google tag's disable flag and stops further measurement on that origin.
Blocked storage retains the choice for the current page only. A storage event
from another tab updates consent, including when all localStorage is cleared.

An accepted choice carries over when a visitor activates a native language link
to another host mapped to this same app. At activation, the script adds
`vj_consent=granted`, preserving the Google `_gl` linker parameter. The receiving
page accepts this marker only with an HTTPS referrer on the other configured
same-app hostname, with no custom port. Missing, external, same-host, different-app
or malformed referrers cannot grant consent. Duplicate or invalid markers are
ignored. The marker is removed from the current URL with `history.replaceState`
before consent initialization, while `_gl`, unrelated query values and the
fragment remain available. Neither transfer nor URL cleanup sends an event.

The receiving domain saves a valid transferred acceptance as `granted`, even if
it previously stored a decline. A decline applies only on the domain where it
was given. On the other domain, a saved choice remains in effect and new visitors
are prompted. Language-link activation removes stale markers when consent is
absent or has been revoked. Normal query retention excludes incoming `vj_consent`
and `_gl` values. Resetting both choices requires clearing site data for both
domains.

The initialization order preserves the Hub's live-network duplicate-view fix:

1. Consent default, then consent update after acceptance.
2. Advertising redaction and linker configuration.
3. Global `gtag('set', {send_page_view:false})`.
4. `gtag('js', new Date())`.
5. Stream config with `send_page_view:false` and sanitized page context.
6. One explicit sanitized `page_view`.

Do not remove the global guard: the per-stream config alone previously allowed
a second automatic page view with the real Google runtime. No hash/history
listener emits additional page views. Page location uses the configured public
path without query or fragment; page title comes from public build metadata;
referrer is limited to an HTTP(S) origin without path, query or fragment.
The `.html` forms and `/index.html` share their clean canonical page address.

## Events

| Event | Trigger and parameters |
| --- | --- |
| `page_view` | One explicit event after consent on each approved public page: `page_location`, `page_title`, `page_referrer`, current `app_name`, `lang`. |
| `download_click` | Application download CTA or an exact `mega.nz` destination: current `app_name`, `platform`, `version`, hostname-only `link_host`, `lang`. The three app platforms are `windows-x64`, `android-arm64`, `windows-installer`; version comes from the validated manifest. |
| `outbound_click` | Other external HTTP(S) links: current `app_name`, hostname-only `link_host`, `lang`. |

Delegation handles download links after the manifest has enabled them and middle
button clicks. Disabled/unavailable downloads do not produce events. Native
language links and links to a host mapped to this same app are excluded from
outbound events. There is no `hub_app_click`, `source_page`, `site_id` or custom
`file_download` event on this app website. Full link URLs, queries, fragments,
filenames and MEGA keys never enter the event payload.

The dependency-only ZIP on the legal page also uses `download_click`, with only
`app_name`, `link_host` and `lang`. Both `platform` and `version` are omitted:
this asset is not a member of the application-download manifest. No empty fields,
extra platform value or application version are assigned to it.

The stream must have Enhanced Measurement disabled, including automatic outbound
clicks, file downloads, search, forms, history views, scroll and video events.
This cannot be enforced by a supported client-side setting. Stream administration
and real Google-runtime acceptance belong to the analytics owner.

## Validation boundary

`node website/test-analytics.mjs` exercises the shipped script with a stub DOM and
data layer. It checks local consent and payload behavior. It does not prove real
Google script behavior, network collection, cross-domain linker decoration or
GA4 ingestion. Live acceptance must separately inspect clean Accept, persisted
grant and Decline branches, waiting at least 20 seconds for duplicate views.

References: [Google's Basic Consent Mode guide](https://developers.google.com/tag-platform/security/guides/consent?consentmode=basic)
and [manual page-view measurement](https://developers.google.com/analytics/devguides/collection/ga4/views).
