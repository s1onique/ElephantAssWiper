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
} eaw_write_context;

/* The write callback.
 *
 * The callback is invoked WHILE the response is being received, so the
 * body bound is enforced on the TRANSFER and not on a buffer that the
 * transport already filled. A body that exceeds the bound ABORTS the
 * transfer at the bound.
 */
static size_t eaw_write_callback(char *data, size_t size, size_t nmemb,
                                  void *userdata)
{
  eaw_write_context *context = (eaw_write_context *)userdata;
  size_t total;

  if (context == NULL || data == NULL || size == 0 || nmemb == 0)
    return 0;

  total = size * nmemb;
  if (context->length + total > context->capacity) {
    size_t capacity = context->capacity == 0 ? 65536 : context->capacity;
    while (capacity < context->length + total)
      capacity *= 2;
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
  context->length += total;
  context->received += total;

  /* The bound is checked AFTER the chunk was copied, because the chunk
   * is the unit that libcurl delivered. The copy is bounded by the
   * chunk size, and the buffer grows to the limit plus one chunk, so a
   * single chunk can never exhaust the memory of EAW. */
  if (context->length > context->limit) {
    /* The bound is reached DURING the transfer: the transfer is aborted
     * here, so the body is never buffered in full.
     *
     * The callback returns a SHORT COUNT rather than zero. libcurl
     * reports a short write as ``CURLE_WRITE_ERROR`` (23), while a zero
     * return aborts the transfer with a DIFFERENT code, and the
     * acquisition vocabulary must name the bound explicitly (B-R05). */
    context->overflowed = 1;
    return context->limit > 0 ? 1 : 0;
  }
  return total;
}

eaw_curl_result eaw_curl_perform(const char *url,
                                  long connect_timeout_ms,
                                  long total_timeout_ms,
                                  long body_limit,
                                  const char *accept_encoding,
                                  char **body_out,
                                  size_t *body_length_out)
{
  eaw_curl_result result;
  eaw_write_context context;
  CURL *handle;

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
   * restricted to HTTP and HTTPS. */
  curl_easy_setopt(handle, CURLOPT_URL, url);
  curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 0L);
  curl_easy_setopt(handle, CURLOPT_SSL_VERIFYPEER, 1L);
  curl_easy_setopt(handle, CURLOPT_SSL_VERIFYHOST, 2L);
  curl_easy_setopt(handle, CURLOPT_PROTOCOLS, (long)(CURLPROTO_HTTP | CURLPROTO_HTTPS));
  curl_easy_setopt(handle, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(handle, CURLOPT_CONNECTTIMEOUT_MS, connect_timeout_ms);
  curl_easy_setopt(handle, CURLOPT_TIMEOUT_MS, total_timeout_ms);
  curl_easy_setopt(handle, CURLOPT_WRITEFUNCTION, eaw_write_callback);
  curl_easy_setopt(handle, CURLOPT_WRITEDATA, (void *)&context);
  curl_easy_setopt(handle, CURLOPT_ACCEPT_ENCODING, accept_encoding);
  curl_easy_setopt(handle, CURLOPT_USERAGENT, "eaw/0.1");
  curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 0L);

  result.code = curl_easy_perform(handle);
  curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &result.status);
  result.received = context.received;
  result.overflowed = (size_t)context.overflowed;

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
  curl_easy_cleanup(handle);
  return result;
}

const char *eaw_curl_version(void)
{
  return curl_version();
}

void eaw_curl_free_body(char *body)
{
  if (body != NULL)
    free(body);
}
