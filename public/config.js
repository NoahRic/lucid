// Runtime API base configuration.
// When hosted on the backend origin (or localhost), relative requests are used.
// When hosted statically on GitHub Pages (noahric.dev/lucid), requests route to the live backend URL.
// Trends Hub URL is intentionally blank in public config; configure your private tailnet URL in the Trends tab.
window.LUCID_APP_CONFIG = {
  defaultApiBaseUrl: 'https://lucid-gravity-companion-576196086568.us-east1.run.app',
  defaultTrendsBaseUrl: '',
};
