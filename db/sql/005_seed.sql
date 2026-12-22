-- 005_seed.sql
-- Reference data. Safe to re-run (idempotent upserts).

SET search_path = app, public;

-- ---------------------------------------------------------------------------
-- Allowed case status transitions (edges of the state machine)
-- ---------------------------------------------------------------------------
INSERT INTO app.case_status_transitions (from_status, to_status) VALUES
    ('diagnosed',          'awaiting_documents'),
    ('diagnosed',          'abandoned'),
    ('awaiting_documents', 'documents_ready'),
    ('awaiting_documents', 'abandoned'),
    ('documents_ready',    'filed'),
    ('documents_ready',    'awaiting_documents'),   -- user has to redo something
    ('documents_ready',    'abandoned'),
    ('filed',              'awaiting_authority'),
    ('filed',              'abandoned'),
    ('awaiting_authority', 'resolved'),
    ('awaiting_authority', 'escalated'),            -- SLA elapsed
    ('awaiting_authority', 'awaiting_documents'),   -- authority asked for more
    ('awaiting_authority', 'abandoned'),
    ('escalated',          'awaiting_authority'),
    ('escalated',          'resolved'),
    ('escalated',          'abandoned')
ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------------
-- EPF rejection-reason taxonomy — STARTING POINT ONLY.
-- These codes and patterns are my best reading of common EPFO rejection remarks.
-- You must validate and extend them against the 100 real rejection strings in
-- backend/tests/evals/rejections.jsonl before trusting them.
-- Patterns are case-insensitive POSIX regexes (applied with ~* in Python via re.IGNORECASE).
-- ---------------------------------------------------------------------------
INSERT INTO app.rejection_reasons (code, label_en, label_hi, patterns, severity, remediation_summary) VALUES
(
    'NAME_MISMATCH',
    'Name mismatch between UAN/EPFO record and Aadhaar or bank',
    'UAN/EPFO रिकॉर्ड और आधार या बैंक में नाम मेल नहीं खाता',
    ARRAY['name\s*(mis)?match', 'name\s+(does\s+not|not)\s+match', 'name\s+differ', 'mismatch\s+in\s+name'],
    3,
    'Correct the name in the EPFO record via a joint declaration (employer-attested) or the online name-correction request, so it matches Aadhaar exactly; then re-file the claim.'
),
(
    'DOB_MISMATCH',
    'Date of birth mismatch between EPFO record and Aadhaar',
    'EPFO रिकॉर्ड और आधार में जन्म तिथि मेल नहीं खाती',
    ARRAY['date\s+of\s+birth', '\mdob\M', 'birth\s+date'],
    3,
    'File a DOB correction with supporting proof (Aadhaar, certificate) through the member portal or joint declaration; re-file after approval.'
),
(
    'FATHER_HUSBAND_NAME_MISMATCH',
    'Father''s / husband''s name mismatch',
    'पिता/पति का नाम मेल नहीं खाता',
    ARRAY['father[''s]*\s+name', 'husband[''s]*\s+name', 'f/h\s+name'],
    2,
    'Submit a joint declaration with the employer to correct the father''s/husband''s name; re-file.'
),
(
    'BANK_DETAILS_INVALID',
    'Bank account / IFSC not seeded, or cheque/passbook image unclear',
    'बैंक खाता/IFSC जुड़ा नहीं है, या चेक/पासबुक की छवि अस्पष्ट है',
    ARRAY['bank\s+(a/c|acc(ount)?)', '\mifsc\M', 'cancell?ed\s+cheque', 'passbook', 'bank\s+details?\s+not\s+(seeded|verified|updated)'],
    2,
    'Seed and verify the bank account (name on account must match UAN name), upload a clear cancelled cheque or passbook first page with name, account number and IFSC visible; re-file.'
),
(
    'DATE_OF_EXIT_MISSING',
    'Date of exit not updated by employer',
    'नियोक्ता द्वारा नौकरी छोड़ने की तिथि अपडेट नहीं की गई',
    ARRAY['date\s+of\s+exit', '\mdoe\M', 'exit\s+date', 'not\s+exited'],
    3,
    'Update the date of exit yourself on the member portal (allowed after two months from last contribution) or ask the employer to mark it; re-file.'
),
(
    'AADHAAR_NOT_SEEDED',
    'Aadhaar not seeded / verified with UAN',
    'UAN के साथ आधार जुड़ा या सत्यापित नहीं है',
    ARRAY['aadha?ar', '\muidai\M', 'e-?kyc'],
    3,
    'Complete Aadhaar e-KYC on the member portal (or via UMANG); ensure demographic details match; re-file after it shows as verified.'
),
(
    'PAN_OR_15G_ISSUE',
    'PAN not verified or Form 15G/15H required (TDS on withdrawal)',
    'PAN सत्यापित नहीं है या फॉर्म 15G/15H आवश्यक है',
    ARRAY['\mpan\M', '15\s*g\M', '15\s*h\M', '\mtds\M'],
    2,
    'Verify PAN under KYC; if service is under five years and amount above the threshold, upload Form 15G/15H with the claim; re-file.'
),
(
    'SERVICE_OVERLAP',
    'Overlapping service periods across employers',
    'नियोक्ताओं के बीच सेवा अवधि ओवरलैप हो रही है',
    ARRAY['overlap'],
    4,
    'Get the previous or current employer to correct the date of joining/exit so periods do not overlap; may need a joint declaration from the employer whose dates are wrong.'
),
(
    'MEMBER_ID_MISMATCH',
    'Member ID / PF account number does not match records',
    'सदस्य आईडी / PF खाता संख्या रिकॉर्ड से मेल नहीं खाती',
    ARRAY['member\s+id', 'pf\s+(a/c|acc(ount)?)\s*(no|number)', 'wrong\s+member'],
    3,
    'Confirm the correct member ID from the passbook, link all previous member IDs to the UAN, and re-file against the right one.'
),
(
    'FORM_INCOMPLETE_OR_UNSIGNED',
    'Claim form incomplete, unsigned, or signature mismatch',
    'दावा फॉर्म अधूरा, बिना हस्ताक्षर, या हस्ताक्षर मेल नहीं खाते',
    ARRAY['signature', 'not\s+signed', 'incomplete', 'form\s+not\s+(filled|complete)'],
    1,
    'Re-submit the claim with all mandatory fields and a signature matching the specimen; online claims need Aadhaar OTP only.'
),
(
    'JOINT_DECLARATION_REQUIRED',
    'Joint declaration from employer required',
    'नियोक्ता से संयुक्त घोषणा (Joint Declaration) आवश्यक है',
    ARRAY['joint\s+declaration', '\mjd\M'],
    3,
    'Prepare the joint declaration form, get it attested by the employer, and submit at the regional office or via the portal; re-file after correction.'
),
(
    'UNKNOWN',
    'Reason not recognised — needs manual or LLM classification',
    'कारण पहचाना नहीं गया — मैन्युअल या LLM वर्गीकरण आवश्यक',
    ARRAY[]::text[],
    3,
    'Fallback bucket. Every case landing here should be reviewed and used to extend the taxonomy.'
)
ON CONFLICT (code) DO UPDATE SET
    label_en            = EXCLUDED.label_en,
    label_hi            = EXCLUDED.label_hi,
    patterns            = EXCLUDED.patterns,
    severity            = EXCLUDED.severity,
    remediation_summary = EXCLUDED.remediation_summary;
