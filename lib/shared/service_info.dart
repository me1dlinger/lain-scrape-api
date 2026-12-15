/// Per-service identity.
///
/// This is the **only** file a service edits when it adopts the shared kit:
/// every other shared module reads these values. Keep them consistent with the
/// package name, the binary name, the image name, the Docker Hub repository and
/// the version tag.
library;

/// Machine-readable id, used for image name, log tags and HMAC domains.
/// Example: `lain-cover-api`.
const String serviceSlug = 'lain-scrape-api';

/// Human-facing brand line, rendered in the site header.
const String serviceTitle = 'Lain Scrape';

/// One or two words describing the API, rendered under the brand.
const String serviceSubtitle = 'Metadata API';

/// Released version, reported by `/api/v1/health`.
const String serviceVersion = '1.0.1';

/// Built-in key used when `API_KEY` and the config file leave it empty.
const String defaultApiKey = 'admin@scrape';

/// Port used when `PORT` is unset.
const int defaultPort = 8385;

/// Default upstream/base URL used when `BASE_URL` is unset, if the service
/// talks to an upstream at all. Empty otherwise.
const String defaultBaseUrl = '';
