## Shared qualification helpers for Elephant Ass Wiper.
##
## The validation logic itself now lives in ONE production module:
## ``src/eaw/qualification/validation.nim``. The receipt generator and the
## qualification negative controls both call it, so a control really
## qualifies the gate (R04, R05).
##
## This module only re-exports the production names for the test tree and
## adds the source-length helper that the tests need. It deliberately
## contains NO second implementation of the qualification rules.

import std/[os, strutils, json]

import ../../src/eaw/qualification/subject
import ../../src/eaw/qualification/validation

export subjectDigest, subjectManifest, subjectFileCount, subjectDigestOf
export validateRecords, evaluateCoverage, evaluateSuites
export evaluateWitnessPlacement, checkSourceLength
export RecordResult, CoverageResult, SuiteResult
export SubjectAuthority, SubjectManifest, SubjectEntry
export isGitRepository
