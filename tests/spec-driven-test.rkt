#lang racket/base

;;; tests/spec-driven-test.rkt — the family's first rule (the fhir repository's CLAUDE.md, "The rule:
;;; everything is spec driven"), held for the modules that write a ValueSet: FHIR's codes are named
;;; through the sets the fhir package generates from the core package (fhir/core/r4), none typed.

(module+ test
  (require rackunit fhir/kernel/spec-driven (prefix-in core: fhir/core/r4/codes))
  (for ([file (in-list '("compile.rkt" "workspace.rkt"))])
    (test-case file
      (check-equal? (literal-problems (collection-file-path file "vcl") #:code-sets core:code-sets
                                      #:issue-makers '())
                    '()))))
