/* The C shim of the libcurl binding of Elephant Ass Wiper.
 *
 * libcurl declares ``curl_easy_setopt`` as a variadic C function. A Nim
 * ``importc`` declaration cannot call a variadic C function with the exact
 * ABI that libcurl expects: the generated call passes an extra length
 * argument and the option value as a POINTER TO AN ARRAY, so libcurl reads
 * the option value from the wrong address.
 *
 * The shim therefore performs every option call in C, where the variadic
 * call is exact. The shim is deliberately tiny and it exposes no logic:
 * it only forwards the options to libcurl.
 */
#ifndef EAW_CURL_SHIM_H
#define EAW_CURL_SHIM_H

#include <curl/curl.h>

/* The shim performs ONE bounded transfer.
 *
 * The write callback aborts the transfer at the body bound, and the
 * transfer carries an independent connection deadline and an independent
 * total deadline. The result is the libcurl code, the HTTP status code,
 * and the number of bytes that the transport delivered.
 */
typedef struct {
  CURLcode code;
  long status;
  size_t received;
  size_t overflowed;
  int rejected_encoding;
  char peer_address[64];
} eaw_curl_result;

eaw_curl_result eaw_curl_perform(const char *url,
                                  long connect_timeout_ms,
                                  long total_timeout_ms,
                                  long body_limit,
                                  const char *accept_encoding,
                                  const char *ca_bundle,
                                  char **body_out,
                                  size_t *body_length_out);

/* The version of the linked libcurl. */
const char *eaw_curl_version(void);

/* The RESOLVER CAPABILITY of the linked libcurl.
 *
 * The capability is READ from the linked library, never assumed. The
 * report carries the asynchronous DNS support, so that the acquisition
 * contract can state the ACTUAL capability instead of a hardcoded claim
 * (B-R10).
 */
int eaw_curl_has_async_dns(void);

/* Whether the linked library uses the SYNCHRONOUS resolver. */
int eaw_curl_has_synchronous_resolver(void);

/* The name of the resolver backend of the linked library. The name is
 * empty when the linked library does not name its resolver.
 */
const char *eaw_curl_resolver_backend(void);

/* Releases a body that ``eaw_curl_perform`` returned.
 *
 * The body is allocated by the C library, so it is released by the C
 * library as well. Releasing it with the allocator of another runtime
 * would corrupt the heap of the process (B-R05).
 */
void eaw_curl_free_body(char *body);

#endif /* EAW_CURL_SHIM_H */
