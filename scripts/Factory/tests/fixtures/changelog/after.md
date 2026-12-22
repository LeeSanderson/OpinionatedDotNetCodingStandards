# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [v1.0.4]

### Added

- `MA0249` (do not use ConfigureAwait(false) in an ASP.NET Core app) is enforced as a
  **warning**.
- `S9500` ("Contains" should be used instead of "Any" for simple equality checks) is
  enforced as an **error**.

### Changed

- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.359.
- Bumped SonarAnalyzer.CSharp from 10.38.0.16364 to 10.39.0.17000.

### Removed

- `S9426` (cancellation tokens should be passed to "await foreach") is no longer reported
  by SonarAnalyzer.CSharp 10.39.0.17000.

## [v1.0.3]

### Changed

- Bumped Meziantou.Analyzer from 3.0.344 to 3.0.357.
