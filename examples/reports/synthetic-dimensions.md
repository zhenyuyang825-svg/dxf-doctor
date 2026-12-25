# DXF Doctor report

Source: synthetic-dimensions.dxf

Issues: 2 | error: 0 | warning: 2 | info: 0

## Top-level entity records

- DIMENSION: 5

## Block-section entity records


## Findings

### Issue 1: DXF-DIM-001 (warning, P2)

- Location: ENTITIES line 45; handle: B; layer: CUT
- Finding: Potential duplicate linear/aligned dimension; prior record line 5, handle A
- Evidence: group (none), raw: (none)
- Expected: Distinct dimension geometry, style and metadata
- Actual: Matched comparable record within absolute component tolerance 0.000001
- Suggestion: Review both records manually; intentional redundant annotation is possible.

### Issue 2: DXF-DIM-002 (warning, P2)

- Location: ENTITIES line 1; handle: (none); layer: CUT
- Finding: Fewer explicitly observed top-level DIMENSION records than the user-configured minimum
- Evidence: group (none), raw: (none)
- Expected: User-configured minimum 6 top-level DIMENSION record\(s\) on layer CUT
- Actual: Observed 5 explicitly assigned record\(s\); 0 top-level DIMENSION record\(s\) have no explicit layer
- Suggestion: Verify the configured expectation and drawing manually, including blocks and unassigned layers; this count does not prove any particular missing dimension.

Read-only inspection. Findings are guidance, not an engineering or CAD conformance certificate.
