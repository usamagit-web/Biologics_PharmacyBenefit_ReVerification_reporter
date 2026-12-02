# Pharmacy Benefit Re-Verification Reporter

Windows / Visual Basic REFramework. Consumes final reporting events, preserves
JSON history in a Storage Bucket and generates daily Excel/KPI email reports.

## Configuration

Main downloads ReporterConfig.json from InsuranceReverification_Configs in
InsuranceReVerification. The project-root JSONh is the local upload copy.
Settings.ReportingQueueName=InsuranceReverification_Reporting_Queue,
ReportingQueueFolder=InsuranceReVerification, HistoryBucketName=
insuranceReverification_events, HistoryBucketFolder=InsuranceReVerification,
HistoryPrefix=Reporter and ReportingTimeZoneId=UTC are configured defaults.

ReportDate must exist: empty selects today's reporting-timezone date; a specific
date uses yyyy-MM-dd. MaxHistoryEvents=10000, MaxReportingItemsPerRun=1000.
Patient queue settings remain separate for isolation/legacy helper checks.
Main never consumes patient queue items.
Use one active Reporter job per history prefix; bucket writes do not provide
distributed compare-and-swap/locking for concurrent writers.

## Runtime and durable files

Main loads/validates retained history before acquiring reporting queue items.
Each item contains EventJson. New events are written and read back before queue
acknowledgment. Identical redelivery does not create another history entry.
Conflicting IDs stop processing without overwriting history.

History key: HistoryPrefix/Events/<ReportingEventId>.json.
Daily workbook key:
HistoryPrefix/Reports/Daily/yyyy-MM-dd/PharmacyBenefit_ReVerification_yyyy-MM-dd.xlsx.

Storage listing uses bucket root with the configured history-prefix filter.
Daily tables are regenerated from retained history, including empty-queue reruns.
The local Summary/Details workbook is read back before replacing the stable
bucket workbook. Retained event days and selected email day are regenerated;
only the selected date is emailed.

## Event contract and totals

Schema-1 EventJson contains SchemaVersion, ReportingEventId, RequestReference,
SourceProcess, SourceAttemptId, VerificationCycle, Outcome, OutcomeRecordedAtUtc,
IsTerminal, IsSimulated, StatusApplied, RetryNumber, MaxRetries and Data.

SourceProcess is Dispatcher or Performer. Outcomes are NoInsuranceChange,
InsuranceChanged, ManualIntervention, BusinessException or SystemException;
Dispatcher publishes failures only. IsTerminal=true; system failures require
exhausted retries; simulated results cannot claim applied status.
Data contains explicit string PatientIdentifier, PatientIdentifierField,
FailedStage, ExceptionType and ExceptionMessage plus available context.
Success requires patient identity; failures require stage/type.
Event IDs use letters, digits, underscore/hyphen. Timestamps are ISO UTC ending Z
with optional fractional seconds.

Logical identity is VerificationCycle plus RequestReference. Latest eligible
final result at each daily cutoff counts once; history retains earlier attempts.
Manual review is separate from success/failure exceptions.
KPI email includes counts, percentages, simulated flags, backlog/rejection notes
and up to 20 encoded follow-up rows; Excel retains details.

Malformed deliveries are reporting Business failures, not patient outcomes.
Storage/conflict/acknowledgment/upload errors stop the run. Queue delivery retries
belong to Orchestrator; framework retries remain zero. Operator recovery is needed
for abandoned/in-progress deliveries, not silent resets.

## Email, verification and release

End Process submits branded success email with the verified workbook, or failure
email without attachment. Notification error preserves the processing cause.
Outlook acceptance does not independently confirm inbox receipt.

User-provided 2026-11-24 logs confirmed three durable events, one verified/uploaded
workbook and success submission. Empty-queue rerun reloaded the same three events.
Exact duplicate delivery and terminal exception integration need separate checks.
Upstream CareTend processing is still simulated.

Offline contract/daily/email tests use explicit local fixture adapters. Main uses
the real queue/bucket adapter. Legacy snapshot helpers remain regression support.
Code checks: uip.cmd rpa validate --project-dir . --output json and
uip.cmd rpa build . --log-level Warn --output json.
Main has live queue/storage/email effects; run only in approved scope.
Review packages use prerelease versions; publishing remains separate.
Historical documentation/reports are archived outside source.
Configuration download bootstrap is configurable through Main arguments in_ConfigBucketName and in_ConfigBucketFolder. Defaults preserve the current bucket/folder. Runtime queue/history folders come from downloaded configuration.

Excel uploads now use ReportsBucketName=insuranceReverification_reports and ReportsBucketFolder=InsuranceReVerification. These required config settings are separate from HistoryBucketName/HistoryBucketFolder. The local ReporterConfig.json targets insuranceReverification_events for JSON history. Before uploading it to the config bucket, pause Reporter runs, copy and verify every retained event under the configured history prefix in the new bucket using the same object keys, and confirm the robot can list, read, and write there. Keep the old history available for rollback and use the existing config until cutover. Report object keys and email attachment generation stay the same. Same-day regeneration writes the new reports bucket; old report objects are not moved or deleted automatically.
"# PharmacyBenefits_reverification_Reporter" 
