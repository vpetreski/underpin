# 0008 One image, two homes

**Status:** accepted, December 2026

## Context

The service is small, holds no state, and is asked in bursts. It could live in Kubernetes beside the monolith, or as a function on AWS Lambda.

## Decision

Kubernetes first, because the monolith would run there and one way to run things is cheaper than two. The same image also starts as a Lambda function, with another command. What is proved is the evaluator, and its hash is the same in both.

## What else was possible

**Lambda only.** Nothing to run at night. But the first call after a pause is slow, and a call has half a second.

## What it costs

The image carries a few files that one of the two homes does not need. The Lambda side was tested in the emulator, which says nothing about permissions, cold starts or scaling.
