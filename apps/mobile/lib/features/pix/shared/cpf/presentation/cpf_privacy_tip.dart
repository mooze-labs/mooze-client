import 'package:mooze_mobile/features/pix/receive_pix/presentation/widgets/info_tips_section.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

/// The icon of the note on where a payer's CPF or CNPJ stays.
const PixIconData cpfPrivacyIcon = PixIcons.lock;

/// Where the CPF or CNPJ of the user's own deposits stays and what it is
/// for: on the payer editor and on the request to register it.
///
/// The app keeps the document in the secure store of the device, with the
/// mnemonic (Keychain on iOS, Keystore on Android), and the Mooze servers
/// do not store it (privacy policy, 3.1). The rule that the payment must
/// come from that holder is not repeated here: the screen that generates
/// the charge states it.
InfoTip cpfPrivacyTip(AppLocalizations t) =>
    InfoTip(pixIcon: cpfPrivacyIcon, text: t.cpf_privacy_notice);

/// The same note for the payer of a charge, on the screen that asks for
/// their document.
///
/// That document belongs to whoever pays the QR code, not to the holder
/// of the user's deposits, and it is kept only when the user saves the
/// payer.
InfoTip cpfPayerPrivacyTip(AppLocalizations t) =>
    InfoTip(pixIcon: cpfPrivacyIcon, text: t.cpf_payer_privacy_notice);
