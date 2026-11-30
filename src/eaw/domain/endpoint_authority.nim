## The authority of the association between a metrics endpoint and a CNPG
## instance.
##
## The predecessor reported a single ``verified`` boolean, and it was set
## as soon as the CONFIGURED instance name matched an observed instance
## whose ownership was positive and whose Pod UID agreed. That establishes
## only that the CONFIGURATION is CONSISTENT with the topology. It does
## NOT establish that the HTTP peer is the Pod that the configuration
## names: a configuration that maps ``elephant-3`` to the URL of
## ``elephant-1`` satisfies every one of those checks while attributing
## the exposition of the primary to the replica (B-R04).
##
## The authority is therefore a LADDER, and every rung names a different
## kind of evidence:
##
##   * ``eaProvisional``    the configuration DECLARES an association and
##                          nothing corroborated it. The evidence is
##                          provisional, and it never establishes an
##                          authoritative replica identity.
##   * ``eaTopologyVerified`` the declared association agrees with the
##                          OBSERVED topology. The Pod UID matches and the
##                          ownership is positive. The association is
##                          consistent with the topology, and the HTTP peer
##                          is STILL unverified.
##   * ``eaEndpointVerified`` the HTTP PEER was established to be the
##                          Pod. Only then does the exposition describe
##                          that instance.
##
## The ladder is MONOTONIC: an endpoint never loses its authority, and a
## lower rung never implies a higher one.
##
## The module is PURE. It reads no clock, consults no adapter and
## performs no I/O. The peer facts are INPUTS.

type
  EndpointAuthority* = enum
    ## The authority of the association between an endpoint and an
    ## instance.
    eaProvisional
      ## The association is only DECLARED by the configuration.
      ##
      ## Nothing corroborated the declaration. The evidence is
      ## PROVISIONAL and it never establishes an authoritative replica
      ## identity (B-R04).
    eaTopologyVerified
      ## The declared association agrees with the OBSERVED topology.
      ##
      ## The declared Pod UID matches the observed Pod UID of a uniquely
      ## and POSITIVELY owned instance. The HTTP peer is still
      ## UNVERIFIED: the configuration could point at another Pod (B-R04).
    eaEndpointVerified
      ## The HTTP PEER was established to be the observed Pod.
      ##
      ## The endpoint that answered is the endpoint of the Pod that the
      ## topology reports. Only this authority makes the exposition an
      ## authoritative description of that instance (B-R04).

  EndpointPeerEvidence* = object
    ## The facts about the HTTP peer of one acquisition.
    ##
    ## Every field is an INPUT. The module never fetches them.
    peerAddress*: string
      ## The ADDRESS that the HTTP peer actually answered on.
      ##
      ## The address is the observed peer, not the configured one. It is
      ## empty when the peer could not be established.
    podAddress*: string
      ## The ADDRESS that the OBSERVED Pod of the instance carries.
      ##
      ## It is empty when the Pod address was not observed.
    peerIsPodAddress*: bool
      ## Whether the peer answered on the ADDRESS of the observed Pod.
      ##
      ## The comparison is the DIRECT evidence that the exposition came
      ## from that Pod. A shared Kubernetes Service answers on the
      ## SERVICE address, and a Service address never equals a Pod
      ## address, so a Service endpoint can never reach this authority
      ## (B-R04).

proc `$`*(authority: EndpointAuthority): string =
  ## The stable name of an authority.
  case authority
  of eaProvisional: "PROVISIONAL"
  of eaTopologyVerified: "TOPOLOGY_VERIFIED"
  of eaEndpointVerified: "ENDPOINT_VERIFIED"

proc endpointAuthority*(peer: EndpointPeerEvidence): EndpointAuthority =
  ## The authority that the peer evidence establishes.
  ##
  ## The evidence is READ, never assumed. An empty peer address, an
  ## empty Pod address and a disagreement all leave the authority at
  ## ``eaProvisional``: an unverifiable peer is never a verified peer
  ## (B-R04).
  if peer.peerAddress.len == 0 or peer.podAddress.len == 0:
    return eaProvisional
  if not peer.peerIsPodAddress:
    return eaProvisional
  eaEndpointVerified

proc composeEndpointAuthority*(declared: EndpointAuthority;
                                peer: EndpointPeerEvidence):
                                EndpointAuthority =
  ## The authority that BOTH levels of evidence establish together.
  ##
  ## The predecessor computed the authority from the PEER evidence alone
  ## and discarded the authority that the BINDING had already established.
  ## The authority is therefore a COMPOSITION of two independent facts:
  ## the declared association with the observed topology, and the identity
  ## of the HTTP peer (D-R04).
  ##
  ## The ladder is MONOTONIC: a lower rung never implies a higher one, and
  ## the composition never yields a higher authority than its weakest
  ## input. A provisional declaration stays provisional, and a verified
  ## peer cannot lift a provisional declaration.
  if declared == eaProvisional:
    return eaProvisional
  let fromPeer = endpointAuthority(peer)
  if fromPeer == eaProvisional:
    # The peer was not established. The association remains consistent with
    # the topology, but it is NOT an authoritative instance identity.
    return eaTopologyVerified
  eaEndpointVerified

proc establishesAuthoritativeInstance*(authority: EndpointAuthority): bool =
  ## Whether the authority makes the exposition an authoritative
  ## description of the instance.
  ##
  ## Only the peer VERIFIED authority does. A topology verified endpoint
  ## is CONSISTENT with the topology, but the exposition could still have
  ## come from another Pod, and a provisional endpoint is a DECLARATION
  ## (B-R04).
  authority == eaEndpointVerified

proc isProvisional*(authority: EndpointAuthority): bool =
  ## Whether the authority is provisional.
  authority == eaProvisional
