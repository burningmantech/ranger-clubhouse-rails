# frozen_string_literal: true

class Setting < ApplicationRecord
  include BasicCacheHelper

  self.table_name = "setting"
  self.primary_key = "name"

  # Type constants
  TYPE_BOOL = "bool"
  TYPE_DATE = "date"
  TYPE_DATETIME = "datetime"
  TYPE_EMAIL = "email"
  TYPE_FLOAT = "float"
  TYPE_INTEGER = "integer"
  TYPE_STRING = "string"
  TYPE_URL = "url"

  # Each AWS task has a cache of its own, and a save clears only the one beside
  # it. This is how long another task, during a deploy, can miss the save.
  CACHE_FOR = 5.minutes

  # Setting name constants
  ACCOUNT_CREATION_EMAIL = "AccountCreationEmail"
  ALLOW_SIGNUPS_WITHOUT_PHOTO = "AllowSignupsWithoutPhoto"
  ALL_YOU_CAN_EAT_EVENT_WEEK_THRESHOLD = "AllYouCanEatEventWeekThreshold"
  ALL_YOU_CAN_EAT_EVENT_PERIOD_THRESHOLD = "AllYouCanEatEventPeriodThreshold"
  AUDITOR_REGISTRATION_ENABLED = "AuditorRegistrationEnabled"
  BROADCAST_CLUBHOUSE_NOTIFY = "BroadcastClubhouseNotify"
  BROADCAST_CLUBHOUSE_SANDBOX = "BroadcastClubhouseSandbox"
  BROADCAST_MAIL_SANDBOX = "BroadcastMailSandbox"
  BROADCAST_MAIL_TEST_ADDRESS = "BroadcastMailTestAddress"
  BROADCAST_SMS_SANDBOX = "BroadcastSMSSandbox"
  CADRE_MEMBER_ON_OFF_BOARDING_FORM_URL = "CadreMemberOnOffBoardingFormURL"
  DAILY_REPORT_EMAIL = "DailyReportEmail"
  DASHBOARD_PERIOD = "DashboardPeriod"
  DATABASE_CREATED_ON = "DatabaseCreatedOn"
  GEMINI_API_KEY = "GeminiAPIKey"
  GEMINI_MODEL = "GeminiModel"
  GOOGLE_ANALYTICS_ID = "GoogleAnalyticsID"
  GOOGLE_GEOCODING_API = "GoogleGeocodingAPI"
  GOOGLE_MAPS_BROWSER_KEY = "GoogleMapsBrowserKey"
  GOOGLE_MAPS_MAP_ID = "GoogleMapsMapId"
  HQ_WINDOW_INTERFACE_ENABLED = "HQWindowInterfaceEnabled"
  JOINING_RANGER_SPECIAL_TEAMS_URL = "JoiningRangerSpecialTeamsUrl"
  MAILING_LIST_UPDATE_REQUEST_EMAIL = "MailingListUpdateRequestEmail"
  MEAL_DATES = "MealDates"
  MEAL_HALF_POG_ENABLED = "MealHalfPogEnabled"
  MEAL_INFO_AVAILABLE = "MealInfoAvailable"
  MOTOR_POOL_PROTOCOL_ENABLED = "MotorPoolProtocolEnabled"
  MVR_DEADLINE = "MVRDeadline"
  ONBOARD_ALPHA_SHIFT_PREP_LINK = "OnboardAlphaShiftPrepLink"
  ONLINE_COURSE_ENABLED = "OnlineCourseEnabled"
  ONLINE_COURSE_SITE_URL = "OnlineCourseSiteUrl"
  MOODLE_DOMAIN = "MoodleDomain"
  MOODLE_TOKEN = "MoodleToken"
  MOODLE_HALF_COURSE_ID = "MoodleHalfCourseId"
  MOODLE_FULL_COURSE_ID = "MoodleFullCourseId"
  MOODLE_SERVICE_NAME = "MoodleServiceName"
  MOODLE_STUDENT_ROLE_ID = "MoodleStudentRoleID"
  PHOTOS_EXPIRED_EMAIL = "PhotosExpiredEmail"
  PHOTO_UPLOAD_ENABLE = "PhotoUploadEnable"
  PROSPECTIVE_APPLICATION_MAIL_SANDBOX = "ProspectiveApplicationMailSandbox"
  RADIO_CHECKOUT_AGREEMENT_ENABLED = "RadioCheckoutAgreementEnabled"
  RADIO_INFO_AVAILABLE = "RadioInfoAvailable"
  RANGER_MANUAL_URL = "RangerManualUrl"
  REQUEST_LOG_ENABLED = "RequestLogEnabled"
  RRN_EMAIL = "RRNEmail"
  SP_TICKET_THRESHOLD = "SpTicketThreshold"
  TICKET_MAIL_PRIORITY_PRICE = "TicketMailPriorityPrice"
  TICKET_MAIL_STANDARD_PRICE = "TicketMailStandardPrice"
  SANDMAN_REQUIRE_AFFIDAVIT = "SandmanRequireAffidavit"
  SANDMAN_REQUIRE_PERIMETER_EXP_WITHIN_YEARS = "SandmanRequirePerimeterExpWithinYears"
  SES_MAX_SEND_RATE = "SesMaxSendRate"
  SES_SNS_TOPIC_ARN = "SesSnsTopicArn"
  SALESFORCE_ENABLE_WRITEBACKS = "SalesforceEnableWritebacks"
  SALESFORCE_AUTH_URL = "SalesforceAuthUrl"
  SALESFORCE_CLIENT_ID = "SalesforceClientId"
  SALESFORCE_CLIENT_SECRET = "SalesforceClientSecret"
  SALESFORCE_PASSWORD = "SalesforcePassword"
  SALESFORCE_USERNAME = "SalesforceUsername"
  SC_TICKET_THRESHOLD = "ScTicketThreshold"
  SEND_WELCOME_EMAIL = "SendWelcomeEmail"
  SHIFT_MANAGEMENT_SELF_ENABLED = "ShiftManagementSelfEnabled"
  SHIFT_CHECK_IN_EARLY_PERIOD = "ShiftCheckInEarlyPeriod"
  SHIFT_CHECK_IN_LATE_PERIOD = "ShiftCheckInLatePeriod"
  SHIRT_LONG_SLEEVE_HOURS_THRESHOLD = "ShirtLongSleeveHoursThreshold"
  SHIRT_SHORT_SLEEVE_HOURS_THRESHOLD = "ShirtShortSleeveHoursThreshold"
  SHOWER_POG_THRESHOLD = "ShowerPogThreshold"
  SHOWER_ACCESS_EVENT_WEEK_THRESHOLD = "ShowerAccessEventWeekThreshold"
  SHOWER_ACCESS_ENTIRE_EVENT_THRESHOLD = "ShowerAccessEntireEventThreshold"
  TAS_ALPHA_FAQ = "TAS_Alpha_FAQ"
  TAS_BOX_OFFICE_OPEN_DATE = "TAS_BoxOfficeOpenDate"
  TAS_DEFAULT_ALPHA_SAP_DATE = "TAS_DefaultAlphaSAPDate"
  TAS_DEFAULT_SOSAP_DATE = "TAS_DefaultSOSAPDate"
  TAS_DEFAULT_SAP_DATE = "TAS_DefaultSAPDate"
  TAS_LSD_PAY_BY_DATE_TIME = "TAS_LSD_PayByDateTime"
  TAS_LSD_TICKET_COST = "TAS_LSD_Ticket_Cost"
  TAS_LSD_VEHICLE_PASS_COST = "TAS_LSD_Vehicle_Pass_Cost"
  TAS_PAY_BY_DATE_TIME = "TAS_PayByDateTime"
  TAS_PICKUP_LOCATIONS = "TAS_Pickup_Locations"
  TAS_SPECIAL_PRICE_VEHICLE_PASS_COST = "TAS_Special_Price_Vehicle_Pass_Cost"
  TAS_SPECIAL_PRICE_TICKET_COST = "TAS_Special_Price_Ticket_Cost"
  TAS_SUBMIT_DATE = "TAS_SubmitDate"
  TAS_TICKET_FAQ = "TAS_Ticket_FAQ"
  TAS_PROVISIONS_FAQ = "TAS_Provisions_FAQ"
  TAS_VP_FAQ = "TAS_VP_FAQ"
  TAS_SAP_DATE_RANGE = "TAS_SAPDateRange"
  TAS_SAPSO_MAX = "TAS_SAPSOMax"
  TAS_SAP_FAQ = "TAS_SAP_FAQ"
  TAS_SAP_REPORT_EMAIL = "TAS_SAP_Report_Email"
  TICKET_VENDOR_EMAIL = "TicketVendorEmail"
  TICKET_VENDOR_NAME = "TicketVendorName"
  TICKETING_PERIOD = "TicketingPeriod"
  TICKETS_AND_STUFF_ENABLE_PNV = "TicketsAndStuffEnablePNV"
  TIMESHEET_CORRECTION_ENABLE = "TimesheetCorrectionEnable"
  TRAINING_SEASONAL_ROLE_ENABLED = "TrainingSeasonalRoleEnabled"
  TROUBLESHOOTER_MENTOR_SURVEY_URL = "TroubleshooterMentorSurveyURL"
  TWILIO_ACCOUNT_SID = "TwilioAccountSID"
  TWILIO_AUTH_TOKEN = "TwilioAuthToken"
  TWILIO_MESSAGING_SERVICE_ID = "TwilioMessagingServiceId"
  TWILIO_SERVICE_ID = "TwilioServiceId"
  VEHICLE_PENDING_EMAIL = "VehiclePendingEmail"
  VOLUNTEER_APPLICATION_ENABLED = "VolunteerApplicationEnabled"
  EVENT_MANAGEMENT_ON_PLAYA_ENABLED = "EventManagementOnPlayaEnabled"

  # The sections of the System Settings page, which sorts them by title. Every
  # setting below names one as its group.
  GROUPS = {
    event_season: "Event Season & Permissions",
    accounts: "Accounts & Applications",
    profile: "Profile & Photos",
    online_course: "Online Course",
    shifts: "Shifts & Timesheets",
    ticketing: "Ticketing",
    setup_access_passes: "Setup Access Passes",
    provisions: "Provisions & Swag",
    vehicles_radios: "Vehicles & Radios",
    links: "Document & Form Links",
    broadcasts: "Broadcasts & Email Delivery",
    twilio: "Twilio",
    google: "Google",
    salesforce: "Salesforce",
    reports: "Reports & Logging"
  }.freeze

  # Setting descriptions and metadata
  DESCRIPTIONS = {
    ACCOUNT_CREATION_EMAIL => {
      description: "Alert email address when accounts register",
      type: TYPE_EMAIL,
      group: :accounts
    },
    ALLOW_SIGNUPS_WITHOUT_PHOTO => {
      description: "Allow shift sign-ups without requiring an approved photo",
      type: TYPE_BOOL,
      group: :shifts
    },
    ALL_YOU_CAN_EAT_EVENT_WEEK_THRESHOLD => {
      description: "Event week hour threshold to earn an All-You-Can-Eat-Pass",
      type: TYPE_INTEGER,
      group: :provisions,
      default: 0
    },
    ALL_YOU_CAN_EAT_EVENT_PERIOD_THRESHOLD => {
      description: "Event period (pre-event,event,post-event weeks) hour threshold to earn an All-You-Can-Eat-Pass",
      type: TYPE_INTEGER,
      group: :provisions,
      default: 0
    },
    AUDITOR_REGISTRATION_ENABLED => {
      description: "Allow Auditors to register for an account in the Clubhouse",
      type: TYPE_BOOL,
      group: :accounts,
      default: true
    },
    BROADCAST_CLUBHOUSE_NOTIFY => {
      description: "Enable RBS notification of new Clubhouse messages",
      type: TYPE_BOOL,
      group: :broadcasts
    },
    BROADCAST_CLUBHOUSE_SANDBOX => {
      description: "Enable RBS Clubhouse Message sandbox mode (Clubhouse messages not created)",
      type: TYPE_BOOL,
      group: :broadcasts
    },
    BROADCAST_MAIL_SANDBOX => {
      description: "Enable RBS sandbox email mode",
      type: TYPE_BOOL,
      group: :broadcasts
    },
    BROADCAST_MAIL_TEST_ADDRESS => {
      description: "Leave blank to send broadcast emails to each Ranger. For testing, enter one address with a ? where the Ranger's id goes: every broadcast email goes there instead (test+?@example.com sends Ranger 8's to test+8@example.com). When BroadcastMailSandbox is on it still stops every email, and until RANGER_CLUBHOUSE_RBS_EMAIL_LIVE is set broadcast email only ever goes to this address. New-message alert emails (Me, Person and HQ Messages) go to this address too.",
      type: TYPE_STRING,
      group: :broadcasts
    },
    BROADCAST_SMS_SANDBOX => {
      description: "Sandbox SMS messages",
      type: TYPE_BOOL,
      group: :broadcasts
    },
    CADRE_MEMBER_ON_OFF_BOARDING_FORM_URL => {
      description: "The Cadre Membership On and Off Boarding Form, linked from the top of the Leadership Ledger",
      type: TYPE_URL,
      group: :links,
      default: "https://docs.google.com/document/d/1o5Fj9ZLW7xim97YqOH3Xk7dtK6Vumg5wLsV3XwPxloQ/edit?usp=sharing"
    },
    DAILY_REPORT_EMAIL => {
      description: "Email address to send the Clubhouse Daily Report",
      type: TYPE_EMAIL,
      group: :reports
    },
    DASHBOARD_PERIOD => {
      description: "The Dashboard Period",
      type: TYPE_STRING,
      group: :event_season,
      default: "auto",
      options: [
        ["After Event / Off Season (November thru March)", "after-event"],
        ["Before Event (November thru mid-to-late August)", "before-event"],
        ["Event Period (Early Man through October)", "event"],
        ["Post Event (September thru November)", "post-event"]
      ]
    },
    DATABASE_CREATED_ON => {
      description: "For the Staging & Training servers, the date database was created on. (automatically set)",
      type: TYPE_DATETIME,
      group: :reports,
      default: ""
    },
    GEMINI_API_KEY => {
      description: "Google Gemini API key used to process freeform text (handle extraction, etc)",
      type: TYPE_STRING,
      group: :google,
      is_credential: true
    },
    GEMINI_MODEL => {
      description: "Google Gemini model used for handle extraction (e.g., gemini-2.5-flash)",
      type: TYPE_STRING,
      group: :google
    },
    GOOGLE_ANALYTICS_ID => {
      description: "The Google Analytics property ID",
      type: TYPE_STRING,
      group: :google
    },
    GOOGLE_GEOCODING_API => {
      description: "Google Maps Platform API key used to geocode mailing addresses (Geocoding API)",
      type: TYPE_STRING,
      group: :google,
      is_credential: true
    },
    GOOGLE_MAPS_BROWSER_KEY => {
      description: "Google Maps Platform API key for the People Location Map (Maps JavaScript API). Visible in the page to everyone who can open the report. It may be the same key as GoogleGeocodingAPI; restrict it by HTTP referrer only when it is a separate key, because a referrer restriction stops geocoding.",
      type: TYPE_STRING,
      group: :google
    },
    GOOGLE_MAPS_MAP_ID => {
      description: "Google Maps Map ID for the People Location Map (JavaScript, default style).",
      type: TYPE_STRING,
      group: :google
    },
    HQ_WINDOW_INTERFACE_ENABLED => {
      description: "Enable the HQ Window Interface (normally enabled during the event)",
      type: TYPE_BOOL,
      group: :event_season,
      default: true
    },
    JOINING_RANGER_SPECIAL_TEAMS_URL => {
      description: "How To Join Ranger Special Teams Document URL",
      type: TYPE_STRING,
      group: :links
    },
    MAILING_LIST_UPDATE_REQUEST_EMAIL => {
      description: "Email address(es) to send a message when an active Ranger requests to update the mailing list subscriptions",
      type: TYPE_EMAIL,
      group: :profile
    },
    MEAL_DATES => {
      description: "Commissary dates and hours",
      type: TYPE_STRING,
      group: :provisions
    },
    MEAL_HALF_POG_ENABLED => {
      description: "Enable or disable issuing of half meal pogs",
      type: TYPE_BOOL,
      group: :provisions,
      default: true
    },
    MEAL_INFO_AVAILABLE => {
      description: "True if meal information is available.",
      type: TYPE_BOOL,
      group: :provisions
    },
    MOTOR_POOL_PROTOCOL_ENABLED => {
      description: "Allow the Vehicle Use Protocol to be signed, and to enable the dashboard prompt",
      type: TYPE_BOOL,
      group: :vehicles_radios,
      default: false
    },
    MVR_DEADLINE => {
      description: "The Clubhouse will show the MVR request form link, if eligible, up until the month and day (not year) at 23:59. Format is MM-DD",
      type: TYPE_STRING,
      group: :vehicles_radios
    },
    ONBOARD_ALPHA_SHIFT_PREP_LINK => {
      description: "Used by the Onboarding Checklist for PNVs. Link to how to prep for your Alpha Shift in the Ranger Manual",
      type: TYPE_STRING,
      group: :links
    },
    ONLINE_COURSE_ENABLED => {
      description: "Enable online course link",
      type: TYPE_BOOL,
      group: :online_course
    },
    ONLINE_COURSE_SITE_URL => {
      description: "Online course Url",
      type: TYPE_STRING,
      group: :online_course
    },
    MOODLE_DOMAIN => {
      description: "The LMS domain name",
      type: TYPE_STRING,
      # The Moodle token is sent to whatever host this names.
      is_credential: true,
      group: :online_course
    },
    MOODLE_TOKEN => {
      description: "Moodle Web Service Token",
      type: TYPE_STRING,
      group: :online_course,
      is_credential: true
    },
    MOODLE_HALF_COURSE_ID => {
      description: "Moodle online course ID for active Rangers (2+ years)",
      type: TYPE_STRING,
      group: :online_course
    },
    MOODLE_FULL_COURSE_ID => {
      description: "Moodle full online course ID for PNVs, Auditors, Binaries, and Inactive Rangers",
      type: TYPE_STRING,
      group: :online_course
    },
    MOODLE_SERVICE_NAME => {
      description: "Moodle service name to use",
      type: TYPE_STRING,
      group: :online_course
    },
    MOODLE_STUDENT_ROLE_ID => {
      description: "The LMS (Moodle) role id to assign to new users (usually student)",
      type: TYPE_INTEGER,
      group: :online_course
    },
    PHOTOS_EXPIRED_EMAIL => {
      description: "Weekly email send when archived photos older than 6 months have been deleted",
      type: TYPE_EMAIL,
      group: :profile
    },
    PHOTO_UPLOAD_ENABLE => {
      description: "Enable Photo Uploading. If disabled, Admins and VCs will still be able to upload photos on another person's behalf.",
      type: TYPE_BOOL,
      group: :profile
    },
    PROSPECTIVE_APPLICATION_MAIL_SANDBOX => {
      description: "Prospective Application Mail Sandbox. Leave blank to allow applicant emails to go to the applicant. For testing purposes, enter an email address to where the messages should be sent to instead.",
      type: TYPE_EMAIL,
      group: :accounts
    },
    RADIO_CHECKOUT_AGREEMENT_ENABLED => {
      description: "Allows the Radio Checkout Agreement to be signed.",
      type: TYPE_BOOL,
      group: :vehicles_radios
    },
    RADIO_INFO_AVAILABLE => {
      description: "True if radio information has been uploaded.",
      type: TYPE_BOOL,
      group: :vehicles_radios
    },
    RANGER_MANUAL_URL => {
      description: "The current Ranger Manual document",
      type: TYPE_STRING,
      group: :links
    },
    REQUEST_LOG_ENABLED => {
      description: "Record every request the Clubhouse answers in the Request Log",
      type: TYPE_BOOL,
      group: :reports,
      default: true
    },
    RRN_EMAIL => {
      description: "The Ranger Regional Network team email address. Use to process Ranger applications.",
      type: TYPE_EMAIL,
      group: :accounts
    },
    SP_TICKET_THRESHOLD => {
      description: "Credit threshold for a Special Price Ticket. Shown on the Schedule and Ticket announce pages",
      type: TYPE_FLOAT,
      group: :ticketing,
      default: 0
    },
    TICKET_MAIL_PRIORITY_PRICE => {
      description: "The price to ship SPTs and Gift Tickets via USPS priority shipping",
      type: TYPE_FLOAT,
      group: :ticketing
    },
    TICKET_MAIL_STANDARD_PRICE => {
      description: "The price to ship SPTs and Gift Tickets via standard USPS standard shipping",
      type: TYPE_FLOAT,
      group: :ticketing
    },
    SANDMAN_REQUIRE_AFFIDAVIT => {
      description: "Require the Sandman Affidavit be signed in order to work a Sandman shift",
      type: TYPE_BOOL,
      group: :shifts,
      default: false
    },
    SANDMAN_REQUIRE_PERIMETER_EXP_WITHIN_YEARS => {
      description: "Require a Sandman to have worked a Burn Perimeter or Sandman positions within X years. Leave blank to skip this check.",
      type: TYPE_INTEGER,
      group: :shifts,
      default: 5
    },
    SES_MAX_SEND_RATE => {
      description: "How many emails per second Amazon SES lets this account send. Broadcast emails go out in batches of this many (50 at most), one batch a second. Leave blank for 40.",
      type: TYPE_INTEGER,
      group: :broadcasts,
      default: 40
    },
    SES_SNS_TOPIC_ARN => {
      description: "ARN of the SNS topic SES publishes delivery, bounce and complaint reports to. Until this is set the /infrastructure/aws-sns endpoint refuses every message.",
      type: TYPE_STRING,
      # The one check on who may post bounce reports, besides the signature.
      is_credential: true,
      group: :broadcasts
    },
    SALESFORCE_ENABLE_WRITEBACKS => {
      description: "Enable Salesforce Object Update",
      type: TYPE_BOOL,
      group: :salesforce
    },
    SALESFORCE_AUTH_URL => {
      description: "Salesforce Production Authentication URL",
      type: TYPE_STRING,
      group: :salesforce,
      is_credential: true
    },
    SALESFORCE_CLIENT_ID => {
      description: "Salesforce Production Client ID",
      type: TYPE_STRING,
      group: :salesforce,
      is_credential: true
    },
    SALESFORCE_CLIENT_SECRET => {
      description: "Salesforce Production Client Secret",
      type: TYPE_STRING,
      group: :salesforce,
      is_credential: true
    },
    SALESFORCE_PASSWORD => {
      description: "Salesforce Production Password (login password + security token)",
      type: TYPE_STRING,
      group: :salesforce,
      is_credential: true
    },
    SALESFORCE_USERNAME => {
      description: "Salesforce Production Username",
      type: TYPE_STRING,
      group: :salesforce,
      is_credential: true
    },
    SC_TICKET_THRESHOLD => {
      description: "Credit threshold for staff credential. Shown on the Schedule and Ticket announce pages",
      type: TYPE_FLOAT,
      group: :ticketing,
      default: 0
    },
    SEND_WELCOME_EMAIL => {
      description: "Enable Welcome email when an account is created",
      type: TYPE_BOOL,
      group: :accounts
    },
    SHIFT_MANAGEMENT_SELF_ENABLED => {
      description: "Enable Shift Management Self permission",
      type: TYPE_BOOL,
      group: :event_season,
      default: false
    },
    SHIFT_CHECK_IN_EARLY_PERIOD => {
      description: "How soon, in minutes, is the person allowed to check into a shift. Set to blank to disable the check.",
      type: TYPE_INTEGER,
      group: :shifts,
      default: 30
    },
    SHIFT_CHECK_IN_LATE_PERIOD => {
      description: "How late, in minutes, is the person allowed to check into a shift. Set to blank to disable the check.",
      type: TYPE_INTEGER,
      group: :shifts,
      default: 15
    },
    SHIRT_LONG_SLEEVE_HOURS_THRESHOLD => {
      description: "Hour threshold to earn a long sleeve shirt",
      type: TYPE_INTEGER,
      group: :provisions,
      default: 0
    },
    SHIRT_SHORT_SLEEVE_HOURS_THRESHOLD => {
      description: "Hour threshold to earn a short sleeve shirt/t-shirt",
      type: TYPE_INTEGER,
      group: :provisions,
      default: 0
    },
    SHOWER_POG_THRESHOLD => {
      description: "Hour threshold to earn a shower pog to The Wet Spot",
      type: TYPE_INTEGER,
      group: :provisions,
      default: 0
    },
    SHOWER_ACCESS_EVENT_WEEK_THRESHOLD => {
      description: "Event week hour threshold to earn shower access for the next event",
      type: TYPE_INTEGER,
      group: :provisions,
      default: 60
    },
    SHOWER_ACCESS_ENTIRE_EVENT_THRESHOLD => {
      description: "Pre-event/event/post-event period hour threshold to earn shower access for the next event",
      type: TYPE_INTEGER,
      group: :provisions,
      default: 130
    },
    TAS_ALPHA_FAQ => {
      description: "Alpha SAP FAQ Link",
      type: TYPE_STRING,
      group: :setup_access_passes
    },
    TAS_BOX_OFFICE_OPEN_DATE => {
      description: "Playa Box Office Opening date and time",
      type: TYPE_DATETIME,
      group: :ticketing
    },
    TAS_DEFAULT_ALPHA_SAP_DATE => {
      description: "Default Alpha SAP Access Date",
      type: TYPE_DATE,
      group: :setup_access_passes
    },
    TAS_DEFAULT_SOSAP_DATE => {
      description: "Default SAP SO Access Date",
      type: TYPE_DATE,
      group: :setup_access_passes
    },
    TAS_DEFAULT_SAP_DATE => {
      description: "Default SAP Access Date",
      type: TYPE_DATE,
      group: :setup_access_passes
    },
    TAS_LSD_PAY_BY_DATE_TIME => {
      description: "The date and time LSD items have to be paid for. Shown on various banners.",
      type: TYPE_DATETIME,
      group: :ticketing
    },
    TAS_LSD_TICKET_COST => {
      description: "LSD Ticket cost in dollars. (cents not supported)",
      type: TYPE_INTEGER,
      group: :ticketing
    },
    TAS_LSD_VEHICLE_PASS_COST => {
      description: "LSD Vehicle Pass cost in dollars. (cents not supported)",
      type: TYPE_INTEGER,
      group: :ticketing
    },
    TAS_PAY_BY_DATE_TIME => {
      description: "The date and time items have (non-LSD & Gift) to be paid for. Shown on the Ticketing is closed page.",
      type: TYPE_DATETIME,
      group: :ticketing
    },
    TAS_PICKUP_LOCATIONS => {
      description: "Locations w/hours to pickup staff credentials and will-call items. Shown on the ticketing page",
      type: TYPE_STRING,
      group: :ticketing
    },
    TAS_SPECIAL_PRICE_VEHICLE_PASS_COST => {
      description: "Special Price Vehicle Pass in dollars. (cents not supported)",
      type: TYPE_INTEGER,
      group: :ticketing
    },
    TAS_SPECIAL_PRICE_TICKET_COST => {
      description: "Special Price Ticket cost in dollars. (cents not supported)",
      type: TYPE_INTEGER,
      group: :ticketing
    },
    TAS_SUBMIT_DATE => {
      description: "Use to tell the user when the regular ticketing window will closed. Format: YYYY-MM-DD.",
      type: TYPE_STRING,
      group: :ticketing
    },
    TAS_TICKET_FAQ => {
      description: "Ticketing FAQ Link",
      type: TYPE_STRING,
      group: :ticketing
    },
    TAS_PROVISIONS_FAQ => {
      description: "Ticketing Provisions FAQ Link",
      type: TYPE_STRING,
      group: :ticketing
    },
    TAS_VP_FAQ => {
      description: "Vehicle Pass FAQ Link",
      type: TYPE_STRING,
      group: :ticketing
    },
    TAS_SAP_DATE_RANGE => {
      description: "Allowable SC & SAP August day range. Use used Format: DD-DD. (just the start & ending days, not month). Use to build SAP date options and the TRS spreadsheet.",
      type: TYPE_STRING,
      group: :setup_access_passes
    },
    TAS_SAPSO_MAX => {
      description: "Max. SAP SO Count",
      type: TYPE_INTEGER,
      group: :setup_access_passes
    },
    TAS_SAP_FAQ => {
      description: "SAP FAQ Link",
      type: TYPE_STRING,
      group: :setup_access_passes
    },
    TAS_SAP_REPORT_EMAIL => {
      description: "Email address(es) to send nightly SAPs Needed Report to",
      type: TYPE_EMAIL,
      group: :setup_access_passes
    },
    TICKET_VENDOR_EMAIL => {
      description: "Ticketing Vendor Support Email",
      type: TYPE_EMAIL,
      group: :ticketing
    },
    TICKET_VENDOR_NAME => {
      description: "Ticketing Vendor Name",
      type: TYPE_STRING,
      group: :ticketing
    },
    TICKETING_PERIOD => {
      description: "Ticketing Period / Season",
      type: TYPE_STRING,
      group: :ticketing,
      options: [
        ["off season - show banked tickets", "offseason"],
        ["announce - tickets have been awarded but ticketing window is not open", "announce"],
        ["open - tickets can be claimed", "open"],
        ["closed - show claims and banks. Changes not directly allowed", "closed"]
      ]
    },
    TICKETS_AND_STUFF_ENABLE_PNV => {
      description: "Enable Ticketing Page for PNVs",
      type: TYPE_BOOL,
      group: :ticketing
    },
    TIMESHEET_CORRECTION_ENABLE => {
      description: "Allow users to submit Timesheet Corrections. Note: The Timecard Year Round permission allows access year round.",
      type: TYPE_BOOL,
      group: :shifts
    },
    TRAINING_SEASONAL_ROLE_ENABLED => {
      description: "Enable Training Seasonal Role",
      type: TYPE_BOOL,
      group: :event_season,
      default: false
    },
    TROUBLESHOOTER_MENTOR_SURVEY_URL => {
      description: "If a person worked a TS Mentor shift, present this url on the dashboard",
      type: TYPE_URL,
      group: :links
    },
    TWILIO_ACCOUNT_SID => {
      description: "Twilio Account SID",
      type: TYPE_STRING,
      group: :twilio,
      is_credential: true
    },
    TWILIO_AUTH_TOKEN => {
      description: "Twilio Authentication Token",
      type: TYPE_STRING,
      group: :twilio,
      is_credential: true
    },
    TWILIO_MESSAGING_SERVICE_ID => {
      description: "Twilio Messaging Service SID (MG…) the Clubhouse texts through",
      type: TYPE_STRING,
      group: :twilio,
      is_credential: true
    },
    TWILIO_SERVICE_ID => {
      description: "Twilio Service ID of SMS Channel",
      type: TYPE_STRING,
      group: :twilio,
      is_credential: true
    },
    VEHICLE_PENDING_EMAIL => {
      description: "Email(s) to notify when vehicle requests are queued up for review. (nightly mail)",
      type: TYPE_EMAIL,
      group: :vehicles_radios
    },
    VOLUNTEER_APPLICATION_ENABLED => {
      description: "Open the public Volunteer Application at /volunteer. Leave off until ready to accept applications; always closed on the training server.",
      type: TYPE_BOOL,
      group: :accounts,
      default: false
    },
    EVENT_MANAGEMENT_ON_PLAYA_ENABLED => {
      description: "Enables the Event Management (E.M.) On Playa, Megaphone Team/Emergency On Playa and Mentor Interface Event roles AND allows E.M. Year Round to view Emergency Contact Info plus read Clubhouse Messages",
      type: TYPE_BOOL,
      group: :event_season
    }
  }.freeze

  # Callbacks
  after_initialize :set_default_value
  # Once committed, not on save: a reader between the delete and the commit
  # would cache the old row again, for CACHE_FOR, in the cache the server and
  # its jobs share -- and turning the broadcast sandbox on would not take.
  after_commit :clear_cache

  # Validations
  validates :name, presence: true
  validate :check_value_type
  validate :check_test_address_pattern, if: -> { name == BROADCAST_MAIL_TEST_ADDRESS && value.present? }

  # Override find to use DESCRIPTIONS and firstOrNew behavior
  def self.find(id)
    desc = DESCRIPTIONS[id]
    return nil unless desc

    find_by(name: id) || new(name: id)
  end

  # Find or raise RecordNotFound
  def self.find!(id)
    result = find(id)
    raise ActiveRecord::RecordNotFound, "Couldn't find Setting with 'name'=#{id}" unless result
    result
  end

  # Delete every stored setting the Clubhouse no longer knows about. A name
  # that is not described here can never be read or edited, so the row only
  # takes up space and confuses anyone reading the table directly.
  #
  # @return [Array<String>] the names that were deleted, in alphabetical order
  def self.purge_undefined!
    rows = where.not(name: DESCRIPTIONS.keys).order(:name).to_a
    rows.each(&:destroy)
    rows.map(&:name)
  end

  # Every described setting whose name contains the filter, stored or not: one
  # with no row comes back unsaved, holding its default, as in Clubhouse 2.
  def self.find_for_query(query)
    names = DESCRIPTIONS.keys
    filter = query[:filter]&.downcase
    names = names.select { |name| name.downcase.include?(filter) } if filter.present?

    rows = where(name: names).index_by(&:name)
    names.map { |name| rows[name] || new(name:) }.sort_by { |s| s.name.downcase }
  end

  # Get the value of a setting or multiple settings
  # @param setting [String, Array<String>] setting name(s)
  # @param throw_on_empty [Boolean] raise error if value is empty
  # @return [Mixed] single value or hash of values
  def self.get_value(setting, throw_on_empty: false)
    is_array = setting.is_a?(Array)
    names = is_array ? setting : [setting]

    lookup = []
    values = {}

    # Find all the cached settings
    names.each do |name|
      desc = DESCRIPTIONS[name]
      raise ArgumentError, "'#{name}' is an unknown setting." unless desc

      # An empty setting is cached like any other, so a strict read asks the table.
      cached_value = throw_on_empty ? :not_found : get_cached(name, desc[:type])
      if cached_value != :not_found
        values[name] = cached_value
      else
        lookup << name
      end
    end

    return values if is_array && lookup.empty?
    return values[names.first] if !is_array && lookup.empty?

    # Lookup the settings from database
    rows = where(name: lookup).index_by(&:name)

    lookup.each do |name|
      row = rows[name]
      desc = DESCRIPTIONS[name]

      value = stored_or_default(row, desc, throw_on_empty)
      set_cached(name, value)
      values[name] = value
    end

    is_array ? values : values[names.first]
  end

  # Put every setting in the cache at once, over whatever an earlier server left
  # there (docker-compose's Redis outlives the web server). Credentials are only
  # cleared: that Redis has no password, so they go in when something uses them.
  def self.cache_all
    credentials, names = DESCRIPTIONS.keys.partition { |name| DESCRIPTIONS[name][:is_credential] }
    rows = where(name: names).index_by(&:name)

    Rails.cache.delete_multi(credentials)
    Rails.cache.write_multi(names.index_with { |name| stored_or_default(rows[name], DESCRIPTIONS[name], false) },
                            expires_in: CACHE_FOR)
  end

  # A setting read straight from the table, past the cache, for a switch every
  # read of which must see the latest save -- whether broadcast email may go
  # out. A cached copy can lag: a reader that fetched the row just before a
  # save committed writes the old value back after the save has cleared it,
  # and the cache keeps it until it expires.
  def self.fresh_value(name)
    stored_or_default(find_by(name:), DESCRIPTIONS.fetch(name), false)
  end

  # Virtual attributes
  def type
    DESCRIPTIONS[name]&.dig(:type)
  end

  def description
    DESCRIPTIONS[name]&.dig(:description)
  end

  def group
    DESCRIPTIONS[name]&.dig(:group)
  end

  def options
    DESCRIPTIONS[name]&.dig(:options)
  end

  def is_credential
    DESCRIPTIONS[name]&.dig(:is_credential) || false
  end

  def default_value
    DESCRIPTIONS[name]&.dig(:default)
  end

  def has_default?
    DESCRIPTIONS[name]&.key?(:default) == true
  end

  def value=(data)
    data = data.split(/[,\n]/).reject(&:blank?).join("\n") if self.type == TYPE_EMAIL
    super data
  end

  private

  def set_default_value
    return if persisted? || value.present?

    desc = DESCRIPTIONS[name]
    self.value = desc[:default] if desc && desc.key?(:default)
  end

  # In production, job workers read settings from the same shared cache as the
  # web server (the Redis beside Puma), so deleting the key is all a worker needs to see
  # the new value -- no restart.
  def clear_cache
    cache_delete(name)
    # Some settings gate which roles a person is granted, and those role sets
    # are cached per person with no expiry.
    RoleManager.purge_all if RoleManager::ROLE_SETTINGS.include?(name)
  end

  def self.get_cached(name, type)
    return :not_found unless cache_exist?(name)

    cast_value(type, cache_read(name))
  end

  def self.set_cached(name, value)
    Rails.cache.write(name, value, expires_in: CACHE_FOR)
  end

  def self.stored_or_default(row, desc, throw_on_empty)
    value = if row&.value
              cast_value(desc[:type], row.value)
            elsif desc.key?(:default)
              cast_value(desc[:type], desc[:default])
            end

    if throw_on_empty && (value.nil? || value == "")
      raise "Setting is empty."
    end

    value
  end

  def self.cast_value(type, value)
    case type
    when TYPE_BOOL
      ActiveModel::Type::Boolean.new.cast(value)
    when TYPE_INTEGER
      value.to_i
    when TYPE_FLOAT
      value.to_f
    else
      value
    end
  end

  # The broadcast test address is a pattern: one address with a ? where each
  # Ranger's id goes. Anything else would send broadcast email nowhere at all.
  def check_test_address_pattern
    return if Rbs.test_address(value, 1)

    errors.add(:value, "The value must be one email address with a single ? before the @, such as test+?@example.com, " \
      "short enough to hold any Ranger's id.")
  end

  def check_value_type
    value = self.value
    return true unless value.present?

    case self.type
    when TYPE_STRING
      true
    when TYPE_BOOL
      if value.empty?
        value = false
        return true
      end
      return true if value.match?(/\A(t|true|1)\z/i)
      return true if value.match?(/\A(f|false|0)\z/i)

      errors.add(:value, "Is not a boolean value (true or false)")
      false
    when TYPE_EMAIL
      return true unless value.present?
      emails = value.split(/[,\n]/).reject(&:blank?)
      return true if emails.empty?

      no_errors = true
      emails.each do |email|
        unless email.match(URI::MailTo::EMAIL_REGEXP)
          no_errors = false
          errors.add(:value, "#{email} is not a valid email address")
        end
      end
      no_errors
    when TYPE_URL
      begin
        URI.parse(value)
        true
      rescue URI::InvalidURIError
        false
      end
    when TYPE_DATETIME
      !!Timeliness.parse(value, :datetime, strict: true)
    when TYPE_DATE
      !!Timeliness.parse(value, :date, strict: true)
    when TYPE_FLOAT
      begin
        Float(value)
        true
      rescue ArgumentError, TypeError
        errors.add(:value, "#{value} is not a valid float value")
        false
      end
    when TYPE_INTEGER
      begin
        Integer(value)
        true
      rescue ArgumentError, TypeError
        errors.add(:value, "#{value} is not a valid integer value")
      end
    else
      raise ArgumentError, "Unknown setting type: #{type.inspect}"
    end
  end
end
