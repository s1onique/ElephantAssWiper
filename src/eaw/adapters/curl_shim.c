/* The C shim of the libcurl binding of Elephant Ass Wiper. */

#include "curl_shim.h"

#include <stdlib.h>
#include <string.h>

/* The write context of ONE transfer. */
typedef struct {
  char *body;
  size_t length;
  size_t capacity;
  size_t limit;
  size_t received;
  int overflowed;
  int rejectedEncoding;
} eaw_write_context;

/* The write callback.
 *
 * The callback is invoked WHILE the response is being received, so the
 * body bound is enforced on the TRANSFER and not on a buffer that the
 * transport already filled. A body that exceeds the bound ABORTS the
 * transfer at the bound.
 *
 * The bound is checked BEFORE the allocation and BEFORE the copy. The
 * predecessor copied the chunk first and checked the bound afterwards,
 * so the buffer could grow beyond the bound by one chunk and the
 * allocation was geometric rather than bounded (B-R11).
 */
static size_t eaw_write_callback(char *data, size_t size, size_t nmemb,
                                  void *userdata)
{
  eaw_write_context *context = (eaw_write_context *)userdata;
  size_t total;
  size_t required;

  if (context == NULL || data == NULL || size == 0 || nmemb == 0)
    return 0;

  /* The multiplication is validated: a chunk whose length overflows the
   * size type cannot be a real chunk, and it must not silently wrap
   * around into a small value (B-R11). */
  if (nmemb != 0 && size > (size_t)-1 / nmemb)
    return 0;
  total = size * nmemb;

  /* The bound is checked BEFORE anything is allocated or copied. The
   * arithmetic is arranged so that it cannot overflow: the comparison
   * is made against the REMAINING capacity of the bound. */
  if (total > context->limit - context->length) {
    /* The bound is reached DURING the transfer: the transfer is aborted
     * here, so the body is never buffered in full.
     *
     * The callback returns ZERO. A short write of ONE byte is
     * indistinguishable from a successful write of ONE byte, and the
     * predecessor returned ``context->limit > 0 ? 1 : 0``, so a body
     * whose offending chunk was exactly one byte reported a successful
     * transfer (B-R11). */
    context->overflowed = 1;
    return 0;
  }

  required = context->length + total;
  if (required > context->capacity) {
    size_t capacity = context->capacity == 0 ? 65536 : context->capacity;
    while (capacity < required) {
      /* The growth is guarded against an overflow of the size type. */
      if (capacity > (size_t)-1 / 2) {
        capacity = required;
        break;
      }
      capacity *= 2;
    }
    {
      char *grown = (char *)realloc(context->body, capacity);
      if (grown == NULL) {
        context->overflowed = 1;
        return 0;
      }
      context->body = grown;
      context->capacity = capacity;
    }
  }
  memcpy(context->body + context->length, data, total);
  context->length = required;
  context->received += total;
  return total;
}

/* Whether the header VALUE is the identity encoding.
 *
 * The comparison is case insensitive, and the only acceptable value is
 * ``identity``. Any other value means that the peer compressed the
 * response, and the response is rejected (B-R12).
 */
static int eaw_is_identity_encoding(const char *value, size_t length)
{
  size_t index;
  size_t significant = 0;
  for (index = 0; index < length; index++) {
    char ch = value[index];
    if (ch == ' ' || ch == '\t')
      continue;
    significant++;
  }
  if (significant != 8)
    return 0;
  for (index = 0; index < significant; index++) {
    char ch = value[index];
    if (ch == ' ')
      continue;
    if (ch >= 'A' && ch <= 'Z')
      ch = (char)(ch + 32);
    if (ch != "identity"[index])
      return 0;
  }
  return 1;
}

/* The response header callback.
 *
 * The compression is PROHIBITED. A response that carries a
 * ``Content-Encoding`` other than ``identity`` is REJECTED, and the
 * transfer is aborted. Requesting the identity encoding is not the
 * same as rejecting a compressed response: the option that requests it
 * also controls the automatic decompression of the response, and a
 * decompression subsystem would enlarge the attack surface beyond the
 * body bound (B-R12).
 */
static size_t eaw_header_callback(char *data, size_t size, size_t nmemb,
                                  void *userdata)
{
  eaw_write_context *context = (eaw_write_context *)userdata;
  size_t total;
  char name[64];
  char value[128];
  size_t nameLength = 0;
  size_t valueLength = 0;
  int inName = 1;
  size_t index;

  if (context == NULL || data == NULL || size == 0 || nmemb == 0)
    return 0;
  if (nmemb != 0 && size > (size_t)-1 / nmemb)
    return 0;
  total = size * nmemb;

  /* Only the leading name and the value are inspected, and both are
   * bounded, so that a hostile peer cannot overflow a fixed buffer. */
  for (index = 0; index < total; index++) {
    char ch = data[index];
    if (inName) {
      if (ch == ':') {
        inName = 0;
      } else if (ch != ' ' && nameLength + 1 < sizeof(name)) {
        name[nameLength++] = ch;
      }
    } else if (valueLength + 1 < sizeof(value)) {
      if (ch == '\r' || ch == '\n')
        break;
      value[valueLength++] = ch;
    }
  }
  name[nameLength] = '\0';
  value[valueLength] = '\0';
  if (nameLength == 0)
    return total;

  /* The header NAME is compared case insensitively, as the HTTP
   * specification requires. */
  for (index = 0; index < nameLength; index++) {
    char ch = name[index];
    if (ch >= 'A' && ch <= 'Z')
      name[index] = (char)(ch + 32);
  }
  if (strcmp(name, "content-encoding") == 0) {
    if (!eaw_is_identity_encoding(value, valueLength)) {
      /* The transfer is aborted: the compressed response is NOT consumed.
       * The context records the rejection, so that the acquisition
       * vocabulary can name it (B-R12).
       *
       * The OVERFLOW flag is NOT touched: the body bound was not
       * reached, and the two facts are DIFFERENT (B-R11). */
      context->rejectedEncoding = 1;
      return 0;
    }
  }
  return total;
}

eaw_curl_result eaw_curl_perform(const char *url,
                                  long connect_timeout_ms,
                                  long total_timeout_ms,
                                  long body_limit,
                                  const char *accept_encoding,
                                  const char *ca_bundle,
                                  char **body_out,
                                  size_t *body_length_out)
{
  eaw_curl_result result;
  eaw_write_context context;
  CURL *handle;
  struct curl_slist *headers = NULL;

  memset(&result, 0, sizeof(result));
  memset(&context, 0, sizeof(context));
  context.limit = body_limit > 0 ? (size_t)body_limit : (size_t)(8 * 1024 * 1024);

  handle = curl_easy_init();
  if (handle == NULL) {
    result.code = CURLE_FAILED_INIT;
    return result;
  }

  /* The options that the acquisition contract requires. The redirects
   * are NOT followed, the TLS verification is ON, and the protocol set is
   * restricted to HTTP and HTTPS.
   *
   * The RESULT of every security critical option is CHECKED. A setopt
   * that fails leaves the option at its DEFAULT, and the default of the
   * proxy option is to USE the environment proxy (B-R09, B-R11). */
  if (curl_easy_setopt(handle, CURLOPT_URL, url) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 0L) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_SSL_VERIFYPEER, 1L) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_SSL_VERIFYHOST, 2L) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_PROTOCOLS,
                        (long)(CURLPROTO_HTTP | CURLPROTO_HTTPS)) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_NOSIGNAL, 1L) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_CONNECTTIMEOUT_MS,
                       connect_timeout_ms) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_TIMEOUT_MS,
                       total_timeout_ms) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_WRITEFUNCTION,
                       eaw_write_callback) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_WRITEDATA, (void *)&context) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_HEADERFUNCTION,
                       eaw_header_callback) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_HEADERDATA, (void *)&context) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_ACCEPT_ENCODING,
                       accept_encoding) != CURLE_OK ||
      curl_easy_setopt(handle, CURLOPT_USERAGENT, "eaw/0.1") != CURLE_OK) {
    /* A security critical option that could not be established REFUSES
     * the transfer. A silent continuation would run with an option that
     * EAW never set (B-R11). */
    curl_easy_cleanup(handle);
    result.code = CURLE_FAILED_INIT;
    return result;
  }

  /* The PROXY is PROHIBITED. An unset proxy option makes libcurl USE
   * the environment configured proxy, and a metrics request carries an
   * internal Kubernetes address that must never leave the cluster
   * through an environment proxy (B-R09).
   *
   * The option is set to the EMPTY string, which explicitly DISABLES
   * the proxy for this transfer. */
  if (curl_easy_setopt(handle, CURLOPT_PROXY, "") != CURLE_OK) {
    curl_easy_cleanup(handle);
    result.code = CURLE_FAILED_INIT;
    return result;
  }

  /* The TRUST ANCHOR. When a CA bundle is supplied, it REPLACES the
   * system trust store for this transfer. The bundle is the INDEPENDENT
   * trust configuration that the TLS qualification needs: it establishes
   * that a trusted certificate with a CORRECT hostname is ACCEPTED, and
   * that an untrusted one is REJECTED (B-R13). */
  if (ca_bundle != NULL && ca_bundle[0] != '\0') {
    if (curl_easy_setopt(handle, CURLOPT_CAINFO, ca_bundle) != CURLE_OK) {
      curl_easy_cleanup(handle);
      result.code = CURLE_FAILED_INIT;
      return result;
    }
  }

  /* The content decoding is DISABLED explicitly. The acceptance of the
   * identity encoding does NOT disable the automatic decompression, and
   * a decompression subsystem would expand a response beyond the body
   * bound (B-R12). */
  if (curl_easy_setopt(handle, CURLOPT_HTTP_CONTENT_DECODING, 0L) != CURLE_OK) {
    curl_easy_cleanup(handle);
    result.code = CURLE_FAILED_INIT;
    return result;
  }

  /* The transfer does not accept a compressed response at all: the
   * header callback aborts the transfer when the peer announces one. */
  headers = curl_slist_append(headers, "Accept: identity");
  if (headers == NULL) {
    curl_easy_cleanup(handle);
    result.code = CURLE_FAILED_INIT;
    return result;
  }
  if (curl_easy_setopt(handle, CURLOPT_HTTPHEADER, headers) != CURLE_OK) {
    curl_slist_free_all(headers);
    curl_easy_cleanup(handle);
    result.code = CURLE_FAILED_INIT;
    return result;
  }

  result.code = curl_easy_perform(handle);
  curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &result.status);
  result.received = context.received;
  result.overflowed = (size_t)context.overflowed;
  result.rejected_encoding = context.rejectedEncoding;

  /* The PEER ADDRESS. The address is the evidence that ties the
   * exposition to a specific Pod, and it is the address that the peer
   * actually answered on. A failed transfer carries NO peer address,
   * because there was no peer (B-R04). */
  {
    char *peer = NULL;
    if (curl_easy_getinfo(handle, CURLINFO_PRIMARY_IP, &peer) == CURLE_OK &&
        peer != NULL) {
      size_t length = strlen(peer);
      if (length >= sizeof(result.peer_address))
        length = sizeof(result.peer_address) - 1;
      memcpy(result.peer_address, peer, length);
      result.peer_address[length] = '\0';
    }
  }

  *body_out = NULL;
  *body_length_out = 0;
  if (context.body != NULL) {
    /* The body is copied into a NUL terminated buffer, and the caller
     * owns it. The transport never returns a pointer into a buffer that
     * it has already released. */
    size_t length = context.length;
    char *body = (char *)malloc(length + 1);
    if (body != NULL) {
      memcpy(body, context.body, length);
      body[length] = '\0';
      *body_out = body;
      *body_length_out = length;
    }
    free(context.body);
  }
  curl_slist_free_all(headers);
  curl_easy_cleanup(handle);
  return result;
}

const char *eaw_curl_version(void)
{
  return curl_version();
}

int eaw_curl_has_async_dns(void)
{
  /* The capability is READ from the linked library. The
   * ``CURL_VERSION_ASYNCHDNS`` feature flag is set when the linked
   * resolver runs the name resolution in a separate thread, and the
   * capability is therefore INTERRUPTIBLE by the total deadline
   * (B-R10). */
  curl_version_info_data *info = curl_version_info(CURLVERSION_NOW);
  if (info == NULL)
    return 0;
  return (info->features & CURL_VERSION_ASYNCHDNS) != 0 ? 1 : 0;
}

int eaw_curl_has_synchronous_resolver(void)
{
  /* The linked library resolved its names with the SYNCHRONOUS resolver.
   * The flag is the DIRECT evidence that the name resolution is not
   * interrupted by the total deadline (B-R10). */
  curl_version_info_data *info = curl_version_info(CURLVERSION_NOW);
  if (info == NULL)
    return 0;
  return (info->features & CURL_VERSION_ASYNCHDNS) == 0 ? 1 : 0;
}

const char *eaw_curl_resolver_backend(void)
{
  /* The NAME of the resolver backend of the linked library.
   *
   * The c-ares backend reports its own name, and the threaded resolver
   * reports nothing. The report is the ACTUAL backend of the linked
   * library, never an assumption (B-R10). */
  curl_version_info_data *info = curl_version_info(CURLVERSION_NOW);
  if (info == NULL)
    return "";
  if (info->ares != NULL && info->ares[0] != '\0')
    return info->ares;
  return "";
}

void eaw_curl_free_body(char *body)
{
  if (body != NULL)
    free(body);
}
