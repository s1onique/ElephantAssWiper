## The binding of a metrics endpoint to an observed instance.
##
## The predecessor derived the instance name from the FIRST COMPONENT of
## the host part of the URL. That is a hostname heuristic, not an identity:
## it neither established that the HTTP server is the identified Pod, nor
## did it accept the ordinary endpoint forms (B-R06).
##
## The binding is therefore STRUCTURED. The configuration DECLARES which
## instance an endpoint belongs to, and the binding ESTABLISHES the Pod
## identity of that instance against the observed topology. The two are
## separate facts:
##
##  * a DECLARED endpoint that matches exactly one observed instance
##    produces a VERIFIED binding;
##  * a DECLARED endpoint that matches no observed instance, or that
##    matches more than one, produces an UNVERIFIED binding, and an
##    unverified binding never establishes an authoritative replica
##    identity: it produces PROVISIONAL evidence only (B-R06).
##
## The module never performs a name-to-name guess. The declared instance
## name is matched EXACTLY against the observed instance names.

import ./metrics_http
import ../domain/observation

proc endpointDeclarations*(configs: seq[HttpConfig]): seq[EndpointDeclaration] =
  ## Reads the DECLARED identity of every configured endpoint.
  ##
  ## The configuration is the structured input. The instance name is read
  ## from the ``instance`` field of the endpoint object, and a declaration
  ## without one is a PROBLEM, never a silent hostname inference (B-R06).
  for config in configs:
    result.add(EndpointDeclaration(config: config))

proc bindEndpoints*(declarations: seq[EndpointDeclaration];
                    cluster: ClusterObservation):
                    (seq[EndpointBinding], seq[string]) =
  ## Binds every declared endpoint to an observed instance.
  ##
  ## The result is (bindings, problems). A binding is only VERIFIED when
  ## the declaration names exactly one observed instance AND the observed
  ## instance is POSITIVELY owned by the observed cluster AND, when the
  ## declaration names a Pod UID, the observed Pod UID agrees (B-R06,
  ## B-R07).
  ##
  ## An endpoint that cannot be verified is still acquired: its evidence is
  ## PROVISIONAL. The problem is reported, so that the caller never
  ## presents provisional evidence as authoritative evidence.
  var bindings: seq[EndpointBinding] = @[]
  var problems: seq[string] = @[]
  for declaration in declarations:
    var matches: seq[InstanceObservation] = @[]
    for observed in cluster.instances:
      if observed.identity.instanceName != declaration.instanceName:
        continue
      matches.add observed
    if matches.len == 0:
      problems.add "the metrics endpoint " &
        sanitizedUrl(declaration.config.url) &
        " does not name an observed instance"
      continue
    if matches.len > 1:
      problems.add "the metrics endpoint " &
        sanitizedUrl(declaration.config.url) &
        " names an ambiguous instance"
      continue
    let observed = matches[0]
    # The ownership must be POSITIVE: an observed ownership of FALSE is
    # an observed result, and it does not establish the authority of the
    # endpoint (B-R07).
    if observed.ownedByCluster.state != esObserved:
      problems.add "the metrics endpoint " &
        sanitizedUrl(declaration.config.url) &
        " names an instance whose ownership was not observed"
      continue
    if not observed.ownedByCluster.value:
      problems.add "the metrics endpoint " &
        sanitizedUrl(declaration.config.url) &
        " names an instance that is not owned by the observed cluster"
      continue
    if observed.identity.podRef.uid.len == 0:
      problems.add "the metrics endpoint " &
        sanitizedUrl(declaration.config.url) &
        " names an instance whose Pod carries no UID"
      continue
    if declaration.podUid.len > 0 and
       declaration.podUid != observed.identity.podRef.uid:
      problems.add "the metrics endpoint " &
        sanitizedUrl(declaration.config.url) &
        " declares a Pod UID that differs from the observed Pod UID"
      continue
    bindings.add(EndpointBinding(config: declaration.config,
      instanceName: observed.identity.instanceName,
      podUid: observed.identity.podRef.uid,
      verified: true))
  (bindings, problems)
