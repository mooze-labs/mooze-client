// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get common_back => 'Volver';

  @override
  String get common_cancel => 'Cancelar';

  @override
  String get common_confirm => 'Confirmar';

  @override
  String get common_save => 'Guardar';

  @override
  String get common_close => 'Cerrar';

  @override
  String get common_continue => 'Continuar';

  @override
  String get common_next => 'Siguiente';

  @override
  String get common_ok => 'OK';

  @override
  String get common_retry => 'Reintentar';

  @override
  String get common_loading => 'Cargando...';

  @override
  String get common_processing => 'Procesando...';

  @override
  String get common_sending => 'Enviando...';

  @override
  String get common_confirming => 'Confirmando...';

  @override
  String get common_verifying => 'Verificando...';

  @override
  String get common_understood => 'Entendido';

  @override
  String get common_no_thanks => 'No, gracias';

  @override
  String get common_max => 'MAX';

  @override
  String get common_yes => 'Sí';

  @override
  String get common_no => 'No';

  @override
  String get common_finish => 'Finalizar';

  @override
  String get nav_home => 'Inicio';

  @override
  String get nav_menu => 'Menú';

  @override
  String get nav_pix => 'Pix';

  @override
  String get onboarding_get_started => 'Comenzar';

  @override
  String get pix_send_confirm_title => 'Confirmar pago';

  @override
  String get pix_send_error_title => 'Error en el pago';

  @override
  String get pix_send_processing_payment => 'Procesando pago...';

  @override
  String get common_taking_longer =>
      'Está tardando más de lo normal. Verifica tu conexión.';

  @override
  String get error_something_went_wrong =>
      'Algo salió mal. Inténtalo de nuevo.';

  @override
  String get send_clipboard_address_found => 'Dirección copiada detectada';

  @override
  String get send_clipboard_use => 'Usar';

  @override
  String get pix_clipboard_key_found => 'Clave PIX copiada detectada';

  @override
  String get deeplink_invalid_payment => 'Enlace de pago inválido';

  @override
  String get error_open_link => 'No se pudo abrir el enlace';

  @override
  String get error_opening_link => 'Error al abrir el enlace';

  @override
  String get error_open_browser => 'No se pudo abrir el navegador.';

  @override
  String get error_load_data =>
      'Error al cargar los datos. Inténtalo de nuevo.';

  @override
  String get error_load_data_short => 'Error al cargar los datos';

  @override
  String get error_load_data_title => 'Error al Cargar los Datos';

  @override
  String get error_no_internet => 'Sin conexión a internet. Verifica tu red.';

  @override
  String get error_server_timeout =>
      'La operación tardó demasiado en responder.';

  @override
  String get error_authentication_failed => 'No se pudo autenticar.';

  @override
  String get settings_title => 'Configuración';

  @override
  String get settings_section_security => 'SEGURIDAD';

  @override
  String get settings_section_appearance => 'APARIENCIA';

  @override
  String get settings_section_language => 'IDIOMA';

  @override
  String get settings_section_currency => 'MONEDA';

  @override
  String get settings_section_account => 'CUENTA Y BENEFICIOS';

  @override
  String get settings_section_legal => 'LEGAL';

  @override
  String get settings_section_developer => 'DESARROLLADOR';

  @override
  String get settings_section_help => 'AYUDA';

  @override
  String get settings_section_advanced => 'AVANZADO';

  @override
  String get settings_low_fee => 'Tarifa económica';

  @override
  String get settings_fees => 'Tarifas';

  @override
  String get low_fee_toggle_title => 'Permitir la tarifa económica';

  @override
  String get low_fee_toggle_subtitle =>
      'Muestra la velocidad Económica al confirmar un swap entre activos';

  @override
  String get custom_fee_toggle_title => 'Permitir una tarifa personalizada';

  @override
  String get custom_fee_toggle_subtitle =>
      'Muestra la opción Personalizada en la velocidad de un envío de Bitcoin on-chain';

  @override
  String get low_fee_warning_title => '¿Activar la tarifa económica?';

  @override
  String get low_fee_warning_message =>
      'Con la tarifa económica, la transacción de Bitcoin puede tardar horas o incluso días en confirmarse, y el swap termina solo después. Si la red descarta la transacción antes de confirmarse, el monto vuelve a tu billetera y tienes que hacer el swap de nuevo.';

  @override
  String get low_fee_warning_confirm => 'Activar';

  @override
  String get settings_view_recovery_phrase => 'Ver frase de recuperación';

  @override
  String get settings_change_pin => 'Cambiar PIN';

  @override
  String get settings_biometric_auth => 'Autenticación biométrica';

  @override
  String get settings_security => 'Seguridad';

  @override
  String get security_session_lock_title => 'Usar bloqueo por Biometría/PIN';

  @override
  String get security_session_lock_subtitle =>
      'Requerir autenticación tras un período de inactividad';

  @override
  String get security_device_passcode_title => 'Usar el código del dispositivo';

  @override
  String get security_device_passcode_subtitle =>
      'Por si olvidas el PIN: vale en lugar del PIN, también para ver la frase de recuperación, cambiar el PIN y salir del modo comerciante. Desactívalo si otras personas saben el código de tu teléfono.';

  @override
  String get security_privacy_shield_title => 'Proteger el selector de apps';

  @override
  String get security_privacy_shield_subtitle =>
      'Ocultar el contenido de la billetera en el selector de apps';

  @override
  String get security_lock_after => 'Bloquear después de';

  @override
  String get security_timeout_immediate => 'Inmediatamente';

  @override
  String get security_timeout_15s => '15 segundos';

  @override
  String get security_timeout_30s => '30 segundos';

  @override
  String get security_timeout_1m => '1 minuto';

  @override
  String get security_timeout_5m => '5 minutos';

  @override
  String get security_weaken_needs_pin =>
      'Los cambios que reducen la protección de la app piden tu PIN antes de aplicarse.';

  @override
  String get privacy_shield_locked_title => 'Aplicación bloqueada';

  @override
  String get privacy_shield_locked_subtitle => 'Autentícate para continuar';

  @override
  String get settings_delete_wallet => 'Eliminar billetera';

  @override
  String get settings_theme => 'Tema';

  @override
  String get settings_visual_effects => 'Efectos visuales';

  @override
  String get settings_language => 'Idioma';

  @override
  String get settings_change_currency => 'Cambiar moneda';

  @override
  String get settings_referral_code => 'Código de referido';

  @override
  String get settings_terms => 'Términos de uso';

  @override
  String get settings_license => 'Licencia GPL';

  @override
  String get settings_logs => 'Registros';

  @override
  String get settings_log_details => 'Detalles del registro';

  @override
  String get settings_contact_support => 'Contactar soporte';

  @override
  String get settings_section_network => 'RED';

  @override
  String get settings_node_config => 'Configuración de nodos';

  @override
  String get node_config_title => 'Configuración de nodos';

  @override
  String get node_config_section_mode => 'MODO';

  @override
  String get node_config_section_custom => 'ENDPOINTS';

  @override
  String get node_config_section_advanced => 'AVANZADO';

  @override
  String get node_config_mode_default_title => 'Modo predeterminado';

  @override
  String get node_config_mode_default_subtitle =>
      'Usa los servidores recomendados por el sistema, con fallback automático entre Bitcoin y Liquid.';

  @override
  String get node_config_mode_custom_title => 'Modo personalizado';

  @override
  String get node_config_mode_custom_subtitle =>
      'Avanzado — conéctate a tus propios servidores Electrum.';

  @override
  String get node_config_advanced_warning =>
      'Solo configura esto si sabes lo que haces. URLs inválidas pueden impedir que la app sincronice.';

  @override
  String get node_config_bitcoin_label => 'Endpoint Bitcoin Mainnet';

  @override
  String get node_config_bitcoin_hint => 'ssl://tu-nodo.tld:50002';

  @override
  String get node_config_bitcoin_helper =>
      'Formato: esquema://host:puerto. Usa ssl:// para conexiones cifradas. Déjalo vacío para usar el nodo predeterminado.';

  @override
  String get node_config_liquid_label => 'Endpoint Liquid Network';

  @override
  String get node_config_liquid_hint => 'tu-nodo.tld:50002';

  @override
  String get node_config_liquid_helper =>
      'Formato: host:puerto. LWK negocia TLS automáticamente. Déjalo vacío para usar el nodo predeterminado.';

  @override
  String get node_config_fallback_toggle_title =>
      'Permitir fallback automático';

  @override
  String get node_config_fallback_toggle_subtitle =>
      'Si tu nodo falla, la app intentará automáticamente los servidores predeterminados.';

  @override
  String get node_config_save => 'Guardar configuración';

  @override
  String get node_config_url_required => 'Obligatorio en modo personalizado';

  @override
  String get node_config_url_invalid =>
      'Usa el formato host:puerto (o esquema://host:puerto)';

  @override
  String get node_config_at_least_one =>
      'Configura al menos un endpoint, o cambia al modo predeterminado.';

  @override
  String get node_config_unsaved_title => 'Cambios sin guardar';

  @override
  String get node_config_unsaved_message =>
      'Tienes cambios que aún no se han guardado. ¿Quieres guardarlos antes de salir?';

  @override
  String get node_config_unsaved_discard => 'Descartar';

  @override
  String get node_config_save_success => 'Configuración de nodos guardada';

  @override
  String node_config_save_error(String error) {
    return 'Error al guardar: $error';
  }

  @override
  String get node_config_load_error =>
      'No se pudo cargar la configuración de nodos';

  @override
  String get support_telegram_open_error => 'No se pudo abrir Telegram';

  @override
  String get support_screen_title => 'Centro de Soporte';

  @override
  String get support_help_title => '¿Cómo podemos ayudar?';

  @override
  String get support_help_subtitle =>
      'Para una atención más rápida, comparte el código de abajo con nuestro soporte.';

  @override
  String get support_user_code_label => 'Tu código de identificación';

  @override
  String get support_user_code_load_error_title =>
      'No se pudo cargar tu código';

  @override
  String get support_user_code_load_error_msg =>
      'Ocurrió un error al cargar tu información';

  @override
  String get support_user_code_not_found => 'No encontramos tu información';

  @override
  String get support_contact_button => 'Hablar con soporte';

  @override
  String get biometric_auth_reason =>
      'Confirma tu identidad para activar la autenticación biométrica';

  @override
  String get biometric_enabled_success => 'Autenticación biométrica activada.';

  @override
  String get biometric_disabled_info => 'Autenticación biométrica desactivada.';

  @override
  String get biometric_disable_error => 'Error al desactivar la biometría.';

  @override
  String get biometric_save_error => 'Error al guardar la configuración.';

  @override
  String biometric_auth_error(String error) {
    return '$error';
  }

  @override
  String get biometric_method_face_id => 'Face ID';

  @override
  String get biometric_method_touch_id => 'Touch ID';

  @override
  String get biometric_method_generic => 'biometría';

  @override
  String biometric_setup_title(String method) {
    return '¿Activar $method?';
  }

  @override
  String biometric_setup_body(String method) {
    return 'Abre tu billetera con $method, de forma más rápida y segura.';
  }

  @override
  String biometric_setup_button(String method) {
    return 'Activar $method';
  }

  @override
  String get biometric_setup_done_title => '¡Listo!';

  @override
  String biometric_setup_done_body(String method) {
    return 'Ahora abres tu billetera con $method.';
  }

  @override
  String get biometric_setup_failed =>
      'No pudimos confirmarlo. Inténtalo de nuevo.';

  @override
  String get biometric_setup_locked =>
      'Bloqueado por demasiados intentos. Desbloquea tu dispositivo e inténtalo de nuevo.';

  @override
  String seed_fetch_error(String error) {
    return 'Error: $error';
  }

  @override
  String get seed_not_found => 'No se encontró ninguna frase de recuperación.';

  @override
  String get seed_screen_title => 'Frase de Recuperación';

  @override
  String get seed_words_of => 'Palabras de ';

  @override
  String get seed_recovery_word => 'Recuperación';

  @override
  String get seed_save_warning =>
      'Anota estas palabras en un lugar seguro. Son la única forma de recuperar tu billetera.';

  @override
  String get screenshot_blocked_title => 'Captura de pantalla bloqueada';

  @override
  String get screenshot_blocked_message =>
      'Esta pantalla contiene información sensible de tu billetera y no puede ser capturada.';

  @override
  String get screenshot_blocked_warning =>
      'Por tu seguridad, nunca tomes capturas de pantalla de tu frase de recuperación (seed phrase). Cualquier persona con acceso a tu frase de recuperación puede obtener el control total de tu billetera.';

  @override
  String get screenshot_blocked_acknowledge => 'Entendido';

  @override
  String get screen_protection_failed_title =>
      'No se pudo proteger la pantalla';

  @override
  String get screen_protection_failed_message =>
      'Tu dispositivo no confirmó el bloqueo de capturas y grabaciones de pantalla. Esta pantalla muestra tu frase de recuperación, así que solo se abre con esa protección activa.';

  @override
  String get screen_protection_warning =>
      'Tu dispositivo no confirmó el bloqueo de capturas y grabaciones de pantalla. Lo que escribas o muestres aquí puede ser capturado.';

  @override
  String get seed_reveal => 'Toca para revelar';

  @override
  String get seed_hide => 'Ocultar frase';

  @override
  String get seed_view_words => 'Palabras';

  @override
  String get seed_view_qr => 'Código QR';

  @override
  String get seed_qr_label => 'Código QR de la frase de recuperación';

  @override
  String get seed_qr_title_prefix => 'Código QR de ';

  @override
  String get seed_qr_title_highlight => 'Recuperación';

  @override
  String get seed_qr_subtitle =>
      'Escanéalo con la app de la billetera de destino para importar tu frase.';

  @override
  String get seed_qr_warning =>
      'Quien tenga este código tiene acceso a tus fondos. No lo compartas ni le tomes foto.';

  @override
  String get seed_confirm_phrase => 'Confirmar frase';

  @override
  String seed_confirmed_words_count(int count) {
    return 'Palabras confirmadas ($count)';
  }

  @override
  String get seed_remove_last => 'Eliminar última';

  @override
  String get pin_confirm_title => 'Confirmar PIN';

  @override
  String get pin_confirm_yours => 'Confirma tu ';

  @override
  String get pin_word => 'PIN';

  @override
  String get pin_confirm_instruction_1 => 'Ingresa nuevamente el ';

  @override
  String get pin_confirm_instruction_2 => 'PIN ';

  @override
  String get pin_confirm_instruction_3 => 'que acabas de crear.';

  @override
  String get pin_change_unauthorized =>
      'Confirma tu PIN actual para cambiarlo. No se cambió nada.';

  @override
  String get pin_mismatch => 'Los PIN no coinciden';

  @override
  String get pin_validate_security => 'Validación de seguridad';

  @override
  String get pin_validate_action => 'Validar ';

  @override
  String get pin_validate_body =>
      'Ingresa tu PIN para continuar de forma segura.';

  @override
  String get pin_incorrect => 'PIN incorrecto. Inténtalo de nuevo.';

  @override
  String get pin_use_biometric => 'Usar biometría';

  @override
  String get pin_use_pin => 'Usar PIN';

  @override
  String get pin_use_device_password => 'Usar contraseña del dispositivo';

  @override
  String get pin_forgot => '¿Olvidaste tu PIN?';

  @override
  String get pin_biometric_unavailable =>
      'Biometría o contraseña del sistema no disponibles.';

  @override
  String get pin_biometric_access_reason =>
      'Usa tu biometría para acceder a tu billetera';

  @override
  String get pin_reset_biometric_reason =>
      'Usa tu biometría o la contraseña del dispositivo para restablecer el PIN';

  @override
  String pin_locked_wait(String time) {
    return 'Demasiados intentos. Inténtalo de nuevo en $time.';
  }

  @override
  String pin_attempts_left(int count) {
    return 'PIN incorrecto. Quedan $count intentos antes del bloqueo.';
  }

  @override
  String get pin_hard_locked =>
      'PIN bloqueado tras 10 intentos fallidos. Confirma tu frase de recuperación para crear un PIN nuevo.';

  @override
  String get pin_recover_action => 'Recuperar con la frase de recuperación';

  @override
  String get pin_recover_title => 'Frase de recuperación';

  @override
  String get pin_recover_body =>
      'Escribe las palabras de tu frase de recuperación, en orden, separadas por espacios. Después creas un PIN nuevo.';

  @override
  String get pin_recover_hint => 'palabra1 palabra2 palabra3 …';

  @override
  String get pin_recover_confirm => 'Confirmar frase';

  @override
  String get pin_recover_mismatch =>
      'Esta no es la frase de recuperación de esta billetera.';

  @override
  String get pin_recover_storage_error =>
      'No se pudo comprobar la frase ahora: falló el almacenamiento del dispositivo. No se cambió nada.';

  @override
  String get pin_check_unavailable =>
      'No se pudo comprobar el PIN ahora. Inténtalo de nuevo.';

  @override
  String get pin_save_error => 'No se pudo guardar el PIN. Inténtalo de nuevo.';

  @override
  String get previous_wallet_title => 'Billetera encontrada ';

  @override
  String get previous_wallet_title_highlight => 'en este dispositivo';

  @override
  String get previous_wallet_body =>
      'Quedó guardada de una instalación anterior de Mooze. Confirma su PIN para seguir donde lo dejaste, o elimínala si no es tuya.';

  @override
  String get previous_wallet_use => 'Usar esta billetera';

  @override
  String get previous_wallet_remove => 'Eliminar del dispositivo';

  @override
  String get previous_wallet_remove_title => 'Eliminar la billetera anterior';

  @override
  String get previous_wallet_remove_warning =>
      'Sin su frase de recuperación, los fondos de esta billetera se pierden para siempre. Elimínala solo si tienes la frase guardada, o si la billetera no tiene fondos.';

  @override
  String get previous_wallet_remove_word => 'ELIMINAR';

  @override
  String previous_wallet_remove_prompt(String word) {
    return 'Para confirmar, escribe $word';
  }

  @override
  String get previous_wallet_remove_confirm => 'Eliminar billetera';

  @override
  String get pin_checking => 'Verificando el PIN';

  @override
  String pin_digits_entered(int count, int total) {
    return '$count de $total dígitos ingresados';
  }

  @override
  String get theme_system => 'Sistema';

  @override
  String get theme_light => 'Claro';

  @override
  String get theme_dark => 'Oscuro';

  @override
  String get visual_effects_automatic => 'Automático';

  @override
  String get visual_effects_automatic_subtitle =>
      'La app usa los efectos ligeros si el dispositivo no puede con los completos';

  @override
  String get visual_effects_automatic_light_subtitle =>
      'Efectos ligeros activados, porque este dispositivo no pudo con los completos';

  @override
  String get visual_effects_full => 'Completos';

  @override
  String get visual_effects_full_subtitle =>
      'Vidrio con desenfoque, brillo y sombras';

  @override
  String get visual_effects_light => 'Ligeros';

  @override
  String get visual_effects_light_subtitle =>
      'Sin desenfoque ni sombras, para que la app sea más rápida';

  @override
  String get language_portuguese => 'Portugués';

  @override
  String get language_english => 'Inglés';

  @override
  String get language_spanish => 'Español';

  @override
  String get language_system => 'Idioma del dispositivo';

  @override
  String get delete_wallet_authorization_required =>
      'Confirma con tu PIN para eliminar la billetera.';

  @override
  String get delete_wallet_title => 'Eliminar billetera';

  @override
  String get delete_wallet_warning_title => 'Cuidado al eliminar tu ';

  @override
  String get delete_wallet_word => 'billetera';

  @override
  String get delete_wallet_warning_subtitle =>
      'Si la eliminas, deberás pasar nuevamente por la verificación TRUST y perderás el acceso a tus fondos si no guardaste tu frase de recuperación.';

  @override
  String get delete_wallet_pix_limits_title => 'Límites PIX';

  @override
  String get delete_wallet_pix_limits_desc =>
      'Entiendo que deberé pasar nuevamente por TRUST y que mis límites de PIX se restablecerán.';

  @override
  String get delete_wallet_funds_loss_title => 'Pérdida de fondos';

  @override
  String get delete_wallet_funds_loss_desc =>
      'Entiendo que perderé el acceso a mis fondos si no guardé mi frase de recuperación.';

  @override
  String get delete_wallet_button => 'Eliminar billetera';

  @override
  String get delete_wallet_error =>
      'Error al eliminar la billetera. Inténtalo de nuevo.';

  @override
  String get referral_title => 'Código de Referido';

  @override
  String get referral_applied_success => '¡Código aplicado con éxito!';

  @override
  String get referral_error_empty_code => 'El código no puede estar vacío.';

  @override
  String get referral_error_invalid_code =>
      'Código inválido. Verifique e inténtelo de nuevo.';

  @override
  String get referral_error_apply_failed =>
      'Error al aplicar el código. Inténtelo de nuevo.';

  @override
  String get referral_error_fetch_failed =>
      'Error al obtener el código de referido.';

  @override
  String get referral_error_validate_failed => 'Error al validar el código.';

  @override
  String get license_title => 'Licencia GPL v3';

  @override
  String get license_subtitle => 'GNU General Public License';

  @override
  String get license_version_line =>
      'Versión 3, 29 de junio de 2007 • Free Software Foundation';

  @override
  String get license_copyleft_title => 'Licencia Copyleft';

  @override
  String get license_copyleft_desc =>
      'Esta licencia garantiza que el software siga siendo libre. Toda distribución debe incluir el código fuente.';

  @override
  String get license_free_software_title => 'Software Libre';

  @override
  String get license_free_software_subtitle => 'Libertad garantizada';

  @override
  String get license_redistributable_title => 'Redistribuible';

  @override
  String get license_redistributable_subtitle => 'Con código fuente';

  @override
  String get license_copyleft_short_title => 'Copyleft';

  @override
  String get license_copyleft_short_subtitle => 'Derivados libres';

  @override
  String get license_copyright_line =>
      'Copyright © 2007 Free Software Foundation, Inc.';

  @override
  String get license_fsf_link => 'Free Software Foundation';

  @override
  String get license_full_link => 'Licencia Completa';

  @override
  String get license_section_preamble => 'Preámbulo';

  @override
  String get license_section_definitions => 'Definiciones';

  @override
  String get license_section_source => 'Código fuente';

  @override
  String get license_section_basic_perms => 'Permisos Básicos';

  @override
  String get license_section_legal_rights =>
      'Protección de los Derechos Legales de los Usuarios';

  @override
  String get license_section_verbatim => 'Distribución de Copias Literales';

  @override
  String get license_section_modified =>
      'Distribución de Versiones Modificadas del Código Fuente';

  @override
  String get license_section_non_source => 'Distribución de Formatos No Fuente';

  @override
  String get license_section_additional => 'Términos Adicionales';

  @override
  String get license_section_termination => 'Terminación';

  @override
  String get license_section_acceptance =>
      'Aceptación No Requerida para Tener Copias';

  @override
  String get license_section_downstream =>
      'Licenciamiento Automático de los Destinatarios Posteriores';

  @override
  String get license_section_patents => 'Patentes';

  @override
  String get license_section_no_surrender =>
      'No Renunciar a la Libertad de los Demás';

  @override
  String get license_section_agpl =>
      'Uso con la Licencia Pública General Affero de GNU';

  @override
  String get license_section_revisions =>
      'Versiones Revisadas de esta Licencia';

  @override
  String get license_section_warranty => 'Renuncia de Garantía';

  @override
  String get license_section_liability => 'Limitación de Responsabilidad';

  @override
  String get license_section_interpretation =>
      'Interpretación de las Secciones 15 y 16';

  @override
  String get license_section_preamble_body =>
      'La Licencia Pública General de GNU es una licencia libre con copyleft para software y otro tipo de obras.\n\nLas licencias de la mayoría del software y otras obras prácticas están diseñadas para privarle de la libertad de compartir y cambiar las obras. Por el contrario, la Licencia Pública General de GNU tiene como objetivo garantizar su libertad para compartir y cambiar todas las versiones de un programa, asegurando que siga siendo software libre para todos sus usuarios.\n\nCuando hablamos de software libre, nos referimos a libertad, no a precio. Nuestras Licencias Públicas Generales están diseñadas para garantizar que usted tenga la libertad de distribuir copias de software libre, que reciba el código fuente o pueda obtenerlo, que pueda modificar el software y que sepa que puede hacer estas cosas.';

  @override
  String get license_section_definitions_body =>
      'Esta Licencia hace referencia a la versión 3 de la Licencia Pública General de GNU.\n\nCopyright también significa las leyes similares al copyright que se aplican a otro tipo de obras, como las máscaras de semiconductores.\n\nEl Programa hace referencia a cualquier obra con copyright licenciada bajo esta Licencia. Cada licenciatario se denomina usted. Los licenciatarios y destinatarios pueden ser personas físicas u organizaciones.\n\nModificar una obra significa copiar o adaptar toda o parte de la obra de una manera que requiera permiso de copyright, distinto de la realización de una copia exacta.';

  @override
  String get license_section_source_body =>
      'El código fuente de una obra significa la forma preferida de la obra para realizar modificaciones en ella. El código objeto significa cualquier forma no fuente de una obra.\n\nUna Interfaz Estándar significa una interfaz que es un estándar oficial definido por un organismo de estándares reconocido o, en el caso de interfaces especificadas para un lenguaje de programación específico, una que es ampliamente utilizada entre los desarrolladores que trabajan en ese lenguaje.';

  @override
  String get license_section_basic_perms_body =>
      'Todos los derechos concedidos bajo esta Licencia se otorgan para el plazo del copyright sobre el Programa, y son irrevocables siempre que se cumplan las condiciones establecidas. Esta Licencia afirma explícitamente su permiso ilimitado para ejecutar el Programa sin modificar.\n\nPuede hacer, ejecutar y propagar obras cubiertas que no transmita, sin condiciones, siempre que su licencia permanezca vigente.';

  @override
  String get license_section_legal_rights_body =>
      'Ninguna obra cubierta debe considerarse parte de una medida tecnológica efectiva bajo ninguna ley aplicable que cumpla las obligaciones del artículo 11 del tratado de copyright de la OMPI.\n\nCuando transmite una obra cubierta, renuncia a cualquier poder legal para prohibir la evasión de medidas tecnológicas.';

  @override
  String get license_section_verbatim_body =>
      'Puede transmitir copias literales del código fuente del Programa tal como lo recibe, en cualquier medio, siempre que publique de manera conspicua y apropiada en cada copia un aviso de copyright apropiado.\n\nPuede cobrar cualquier precio o ningún precio por cada copia que transmita, y puede ofrecer soporte o protección de garantía a cambio de una tarifa.';

  @override
  String get license_section_modified_body =>
      'Puede transmitir una obra basada en el Programa, o las modificaciones para producirla a partir del Programa, en forma de código fuente bajo los términos de la sección 4, siempre que también cumpla todas estas condiciones:\n\na) La obra debe llevar avisos prominentes que indiquen que la modificó y que proporcionen una fecha relevante.\nb) La obra debe llevar avisos prominentes que indiquen que se publica bajo esta Licencia.';

  @override
  String get license_section_non_source_body =>
      'Puede transmitir una obra cubierta en forma de código objeto bajo los términos de las secciones 4 y 5, siempre que también transmita la Fuente Correspondiente legible por máquina bajo los términos de esta Licencia.\n\nLa Fuente Correspondiente puede estar en un servidor diferente operado por usted o un tercero que admita instalaciones de copia equivalentes.';

  @override
  String get license_section_additional_body =>
      'Los permisos adicionales son términos que complementan los términos de esta Licencia haciendo excepciones a una o más de sus condiciones. Los permisos adicionales que sean aplicables a todo el Programa deben tratarse como si estuvieran incluidos en esta Licencia.\n\nPuede incluir permisos adicionales sobre el material que añada a una obra cubierta, para el que tenga o pueda dar el permiso de copyright apropiado.';

  @override
  String get license_section_termination_body =>
      'No puede propagar ni modificar una obra cubierta, excepto según lo expresamente previsto en esta Licencia. Cualquier intento de propagar o modificarla es nulo y terminará automáticamente sus derechos bajo esta Licencia.\n\nSin embargo, si cesa toda violación de esta Licencia, su licencia de un titular de copyright específico se restablece provisionalmente.';

  @override
  String get license_section_acceptance_body =>
      'No está obligado a aceptar esta Licencia para recibir o ejecutar una copia del Programa. La propagación auxiliar de una obra cubierta que ocurra únicamente como consecuencia del uso de transmisión entre pares para recibir una copia tampoco requiere aceptación.';

  @override
  String get license_section_downstream_body =>
      'Cada vez que transmita una obra cubierta, el destinatario recibe automáticamente una licencia de los licenciantes originales para ejecutar, modificar y propagar esa obra, sujeto a esta Licencia.\n\nNo puede imponer restricciones adicionales sobre el ejercicio de los derechos otorgados o afirmados bajo esta Licencia.';

  @override
  String get license_section_patents_body =>
      'Un contribuidor es un titular de copyright que autoriza el uso bajo esta Licencia del Programa o una obra en la que se basa el Programa.\n\nCada contribuidor le otorga una licencia de patente no exclusiva, mundial y libre de regalías bajo las reclamaciones de patente esenciales de dicho contribuidor.';

  @override
  String get license_section_no_surrender_body =>
      'Si se le imponen condiciones, ya sea por orden judicial, acuerdo u otro modo, que contradigan las condiciones de esta Licencia, no le eximen de las condiciones de esta Licencia.\n\nSi no puede transmitir una obra cubierta de forma que satisfaga simultáneamente sus obligaciones bajo esta Licencia y cualquier otra obligación pertinente, entonces no puede transmitirla en absoluto.';

  @override
  String get license_section_agpl_body =>
      'Sin perjuicio de cualquier otra disposición de esta Licencia, tiene permiso para vincular o combinar cualquier obra cubierta con una obra licenciada bajo la versión 3 de la Licencia Pública General Affero de GNU en una sola obra combinada.';

  @override
  String get license_section_revisions_body =>
      'La Free Software Foundation puede publicar versiones revisadas y/o nuevas de la Licencia Pública General de GNU de vez en cuando. Estas nuevas versiones serán similares en espíritu a la versión actual, pero pueden diferir en detalle para abordar nuevos problemas o preocupaciones.\n\nA cada versión se le asigna un número de versión distintivo.';

  @override
  String get license_section_warranty_body =>
      'NO HAY NINGUNA GARANTÍA PARA EL PROGRAMA, EN LA MEDIDA PERMITIDA POR LA LEY APLICABLE. EXCEPTO CUANDO SE INDIQUE LO CONTRARIO POR ESCRITO, LOS TITULARES DEL COPYRIGHT Y/U OTRAS PARTES PROPORCIONAN EL PROGRAMA TAL CUAL SIN GARANTÍA DE NINGÚN TIPO.\n\nTODO EL RIESGO EN CUANTO A LA CALIDAD Y EL RENDIMIENTO DEL PROGRAMA RECAE SOBRE USTED. SI EL PROGRAMA RESULTA DEFECTUOSO, USTED ASUME EL COSTO DE TODOS LOS SERVICIOS, REPARACIONES O CORRECCIONES NECESARIOS.';

  @override
  String get license_section_liability_body =>
      'EN NINGÚN CASO, A MENOS QUE LO EXIJA LA LEY APLICABLE O SE ACUERDE POR ESCRITO, CUALQUIER TITULAR DEL COPYRIGHT, O CUALQUIER OTRA PARTE QUE MODIFIQUE Y/O TRANSMITA EL PROGRAMA COMO SE PERMITE ANTERIORMENTE, SERÁ RESPONSABLE DE DAÑOS.\n\nESTO INCLUYE CUALQUIER DAÑO GENERAL, ESPECIAL, INCIDENTAL O CONSECUENTE QUE SURJA DEL USO O DE LA IMPOSIBILIDAD DE USAR EL PROGRAMA, INCLUSO SI DICHO TITULAR U OTRA PARTE HAN SIDO ADVERTIDOS DE LA POSIBILIDAD DE TALES DAÑOS.';

  @override
  String get license_section_interpretation_body =>
      'Si la renuncia de garantía y la limitación de responsabilidad mencionadas anteriormente no pueden tener efecto legal local según sus términos, los tribunales revisores aplicarán la ley local que más se aproxime a una renuncia absoluta de toda responsabilidad civil en relación con el Programa, a menos que una garantía o asunción de responsabilidad acompañe a una copia del Programa a cambio de una tarifa.';

  @override
  String get license_end_terms => 'FIN DE LOS TÉRMINOS Y CONDICIONES';

  @override
  String get terms_title => 'Términos de Uso';

  @override
  String get terms_subtitle => 'Mooze Wallet';

  @override
  String get terms_intro =>
      'Al usar la aplicación Mooze, aceptas íntegramente estos términos. Léelos atentamente antes de continuar.';

  @override
  String get terms_warning_title => 'Aviso Importante';

  @override
  String get terms_warning_message =>
      'Eres el único responsable de mantener tu frase de recuperación segura. La pérdida de esta información implica la pérdida irreversible de tus activos digitales.';

  @override
  String get terms_self_custody_title => 'Autocustodia';

  @override
  String get terms_self_custody_subtitle => 'Tú controlas tus fondos';

  @override
  String get terms_privacy_title => 'Privacidad';

  @override
  String get terms_privacy_subtitle => 'Datos protegidos';

  @override
  String get terms_beta_title => 'Beta';

  @override
  String get terms_beta_subtitle => 'En desarrollo';

  @override
  String get terms_last_updated => 'Última actualización: 18/04/2026';

  @override
  String get terms_privacy_policy_link => 'Ver Política de Privacidad';

  @override
  String get terms_preamble => 'Preámbulo — Oferta Pasiva y Autoacceso';

  @override
  String get terms_preamble_body =>
      'Los presentes Términos de Uso rigen la relación entre Mooze Labs LLC y el Usuario que, por iniciativa propia y exclusiva, obtiene, instala y utiliza la aplicación Mooze Wallet.\n\nLa puesta a disposición de la Aplicación en plataformas de distribución global (Google Play Store, Apple App Store, tiendas similares o repositorio público de APK) constituye una mera colocación pasiva de software. Cualquier utilización de la Aplicación deriva de una búsqueda activa y del interés voluntario del Usuario, quien declara acceder a Mooze por decisión personal.';

  @override
  String get terms_section_1 => '1. Aceptación de los Términos';

  @override
  String get terms_section_2 => '2. Naturaleza Jurídica de Mooze';

  @override
  String get terms_section_3 => '3. Definiciones';

  @override
  String get terms_section_4 => '4. Descripción de los Servicios';

  @override
  String get terms_section_5 => '5. Modelo No Custodial y Autocustodia';

  @override
  String get terms_section_6 => '6. Responsabilidades del Usuario';

  @override
  String get terms_section_7 => '7. Tarifas y Cargos por Servicio';

  @override
  String get terms_section_8 =>
      '8. Referencia de Precios y Ausencia de Recomendación de Inversión';

  @override
  String get terms_section_9 => '9. Limitación de Responsabilidad';

  @override
  String get terms_section_10 => '10. Política Antifraude y Seguridad';

  @override
  String get terms_section_11 =>
      '11. Monitoreo, Prevención de Fraudes y Suspensión de Servicios';

  @override
  String get terms_section_12 =>
      '12. Obligaciones Legales del Usuario y Restricciones Jurisdiccionales';

  @override
  String get terms_section_13 => '13. Jurisdicción y Ley Aplicable';

  @override
  String get terms_section_14 => '14. Resolución de Disputas';

  @override
  String get terms_section_15 => '15. Propiedad Intelectual';

  @override
  String get terms_section_16 => '16. Disposiciones Generales';

  @override
  String get terms_section_17 => '17. Edad Mínima';

  @override
  String get terms_section_18 => '18. Modificaciones de los Términos';

  @override
  String get terms_section_19 => '19. Contacto';

  @override
  String get privacy_section_header => 'Política de Privacidad — Mooze Wallet';

  @override
  String get privacy_section_1 => '1. Compromiso con la Privacidad';

  @override
  String get privacy_section_2 => '2. Definiciones';

  @override
  String get privacy_section_3 => '3. Datos Recopilados y No Recopilados';

  @override
  String get privacy_section_4 =>
      '4. Tratamiento de Datos en Operaciones con Referencial Fiat';

  @override
  String get privacy_section_5 => '5. Intercambio de Datos';

  @override
  String get privacy_section_6 => '6. Comunicación con Mooze';

  @override
  String get privacy_section_7 => '7. Seguridad';

  @override
  String get privacy_section_8 => '8. Retención de Datos';

  @override
  String get privacy_section_9 =>
      '9. Derechos del Usuario (LGPD y Jurisdicciones Equivalentes)';

  @override
  String get privacy_section_10 =>
      '10. Jurisdicción de Datos y Transferencias Internacionales';

  @override
  String get privacy_section_11 => '11. Modificaciones';

  @override
  String get privacy_section_12 => '12. Contacto';

  @override
  String get terms_section_1_body =>
      '1.1. Al acceder, instalar o utilizar la aplicación Mooze Wallet (\"Aplicación\"), el Usuario declara haber leído, comprendido y aceptado íntegramente los presentes Términos de Uso (\"Términos\") y la Política de Privacidad que los acompaña.\n\n1.2. La utilización de la Aplicación constituye la aceptación expresa, informada, consciente e irrevocable de todas las disposiciones contenidas en este documento.\n\n1.3. En caso de que el Usuario no esté de acuerdo con cualquier disposición de estos Términos, deberá cesar inmediatamente la utilización de la Aplicación, desinstalarla de sus dispositivos y abstenerse de cualquier interacción con los Servicios. La continuidad del uso de la Aplicación, después de la publicación de estos Términos o de versiones actualizadas posteriormente, constituye la conformidad íntegra con los términos vigentes.\n\n1.4. Estos Términos constituyen un contrato vinculante internacional entre el Usuario y Mooze Labs LLC, regido exclusivamente por las leyes de la República de las Islas Marshall (\"RMI\"), dentro de los límites establecidos en la Sección 13.\n\n1.5. El Usuario reconoce que obtuvo la Aplicación a través de información libre y conocida, con decisión propia final, siendo el único responsable capaz.';

  @override
  String get terms_section_2_body =>
      '2.1. Mooze Labs LLC (\"Mooze\") es una sociedad de responsabilidad limitada regularmente constituida conforme a la Associations Law de la República de las Islas Marshall (Título 52, Marshall Islands Revised Code), RMI.\n\n2.2. Mooze actúa exclusivamente como proveedora de servicios de software (Software-as-a-Service). Su actividad consiste en el desarrollo, mantenimiento y puesta a disposición de infraestructura tecnológica para la operación de billeteras digitales autocustodiales en las redes Bitcoin, Liquid Network y Lightning Network, así como en la orquestación programática de llamadas de software (API calls) entre el dispositivo del Usuario e infraestructuras de terceros.\n\n2.3. Mooze NO es, no opera como, no se presenta como, y no debe ser interpretada como:\n(a) corredora, exchange, plataforma de negociación, plataforma de trading, formador de mercado (market maker) o plataforma de liquidez de activos digitales;\n(b) institución financiera, institución de pago, sociedad de crédito, cooperativa de crédito o entidad equiparada;\n(c) prestadora de servicios de cambio, casa de cambio u operadora de cambio;\n(d) transmisora de dinero (money transmitter) o prestadora de servicios monetarios (money services business — MSB);\n(e) prestadora de servicios de activos virtuales (Virtual Asset Service Provider — VASP) en los términos de la Banking (Amendment) Act, 2020 — P.L. 2020-61, Sección 102(ii), de la República de las Islas Marshall;\n(f) prestadora de servicios de activos virtuales en los términos de la Ley n.º 14.478/2022 (Marco Legal de los Criptoactivos de Brasil) o de la Resolución CVM n.º 175;\n(g) entidad sujeta a las obligaciones de la FATF Recommendation 15 en calidad de VASP;\n(h) custodio, depositaria, depositaria fiel o administradora de activos digitales o de recursos financieros de terceros;\n(i) consultora de inversiones, prestadora de asesoramiento financiero o analista de valores mobiliarios.\n\n2.4. Mooze no ejerce custodia, posesión, control discrecional de saldos en nombre de usuarios, titularidad, dominio, derecho de uso, goce o disposición sobre cualesquiera activos digitales o valores monetarios pertenecientes al usuario. El procesamiento transitorio, programático y automatizado de activos digitales por la infraestructura de Mooze durante la ejecución de los Servicios constituye un enrutamiento técnico, análogo al procesamiento de paquetes de datos por un equipo de red (enrutador), sin que Mooze adquiera, en ningún momento ni bajo ninguna forma, derecho, interés, titularidad beneficiaria (beneficial ownership).\n\n2.5. Mooze no realiza, en ninguna hipótesis: (i) operaciones de exchange; (ii) conversión entre monedas fiduciarias; (iii) conversión entre moneda fiduciaria y activo digital o entre activos digitales ejecutada en nombre del Usuario y su titularidad; (iv) intermediación financiera; (v) transmisión de valores en nombre de terceros. Toda y cualquier operación que involucre moneda fiduciaria (reales brasileños) es procesada íntegramente por socios regulados por el Banco Central de Brasil, conforme a lo descrito en la Sección 4. Toda y cualquier conversión entre activos digitales es ejecutada directamente por el Usuario, mediante protocolos descentralizados peer-to-peer (atomic swap), sin que Mooze actúe como contraparte.\n\n2.6. En los términos de la Banking (Amendment) Act, 2020 (P.L. 2020-61) de la República de las Islas Marshall, Capítulo 1, Sección 102(ii), la definición de VASP (Virtual Asset Service Provider) abarca exclusivamente a personas naturales o jurídicas que, como actividad empresarial y \"por cuenta o en nombre de otra persona natural o jurídica\" (\"for or on behalf of another natural or legal person\"), realizan una o más de las siguientes actividades: (i) cambio entre activos virtuales y monedas fiduciarias; (ii) cambio entre formas de activos virtuales; (iii) transferencia de activos virtuales; (iv) custodia y/o administración de activos virtuales o de instrumentos que permitan el control sobre activos virtuales; (v) participación y provisión de servicios financieros relacionados con la oferta y/o venta de un activo virtual por un emisor. Mooze no realiza ninguna de las actividades (i) a (v) \"por cuenta o en nombre\" de terceros, dado que: (a) opera exclusivamente como proveedora de software no custodial; (b) no posee, ni tiene capacidad técnica de poseer, claves privadas del Usuario; (c) no ejecuta conversiones en nombre del Usuario, limitándose a orquestar llamadas programáticas entre el Usuario y proveedores terceros; (d) no participa como contraparte en ninguna transferencia o atomic swap.\n\n2.7. Mooze no está sujeta a las AML Regulations 2002 de la República de las Islas Marshall (con sus enmiendas) en calidad de VASP, por no satisfacer el criterio legal de prestación de servicio \"por cuenta o en nombre\" de terceros. El cumplimiento de las obligaciones de prevención del lavado de dinero (AML), conozca a su cliente (KYC) y de la \"Travel Rule\" relativa a transferencias superiores a USD 1.000,00 corresponde exclusivamente a los Socios Regulados y demás VASPs intervinientes en el flujo operativo descrito en la Sección 4.\n\n2.8. Mooze es miembro oficial de la Liquid Federation (Blockstream), con PAK Entry activo, lo que acredita su participación en el ecosistema de la Liquid Network como entidad tecnológica. La participación en la Liquid Federation constituye un vínculo técnico-operativo, y no un vínculo societario, de representación ni de responsabilidad solidaria con Blockstream o con los demás miembros de la federación.';

  @override
  String get terms_section_3_body =>
      'A los efectos de estos Términos, los siguientes términos tienen los significados indicados:\n\n3.1. \"Aplicación\" o \"Mooze Wallet\": software de billetera digital autocustodial desarrollado por Mooze, puesto a disposición para dispositivos móviles iOS y Android (a través de tiendas como Google Play Store, Apple App Store y similares, también mediante archivo APK de distribución directa).\n\n3.2. \"Usuario\": persona natural, mayor de 18 (dieciocho) años y con plena capacidad civil, que instala, accede o utiliza la Aplicación por iniciativa propia.\n\n3.3. \"Autocustodia\" o \"Self-Custody\": modelo en el cual el Usuario posee control técnico exclusivo sobre sus claves privadas y frases semilla (seed phrases), sin que Mooze o cualquier tercero tenga acceso, copia, conocimiento o capacidad técnica de reconstruir dicha información.\n\n3.4. \"Frase Semilla\" o \"Seed Phrase\": secuencia de 12 (doce) o 24 (veinticuatro) palabras, generada localmente en el dispositivo del Usuario de acuerdo con el estándar abierto BIP39, que constituye el único mecanismo de recuperación de la billetera digital del Usuario.\n\n3.5. \"Liquid Network\": sidechain federada de Bitcoin, desarrollada y mantenida por Blockstream y por la Liquid Federation, que permite la emisión y transferencia de activos digitales con tecnología de Confidential Transactions.\n\n3.6. \"DEPIX\": token digital emitido en la Liquid Network por Eulen.app LLC (entidad constituida en San Cristóbal y Nieves — Saint Kitts and Nevis) en cooperación con el proyecto depix.info, cuyo valor está vinculado al real brasileño (BRL) en la proporción de 1 (un) DEPIX por R\$ 1,00 (un real). Conforme a lo descrito en el whitepaper público disponible en depix.info, el DEPIX está colateralizado parcialmente en monedas fiduciarias y mayoritariamente en Bitcoin, mediante protocolos NITI (Non-custodial Interlinked Tokenization Infrastructure) en las redes on-chain y en la Liquid Network. Mooze NO es emisora, administradora, garante ni responsable de la paridad, el respaldo o la liquidez del DEPIX.\n\n3.7. \"L-BTC\": representación técnica de Bitcoin en la Liquid Network, emitida 1:1 contra Bitcoin depositado en el peg-in federado, utilizada para transacciones dentro de dicha red.\n\n3.8. \"Atomic Swap\": mecanismo criptográfico de intercambio directo entre dos activos digitales, ejecutado directamente en la blockchain o sidechain, sin intermediario custodio, en el cual ambos extremos de la transacción se concretan simultáneamente o ninguno de ellos se hace efectivo (all-or-nothing).\n\n3.9. \"SideSwap\": protocolo público y de código abierto para la ejecución de atomic swaps en la Liquid Network.\n\n3.10. \"Confidential Transactions\": tecnología nativa de la Liquid Network que oculta montos y tipos de activos en las transacciones, que son visibles solo para las partes involucradas mediante las respectivas blinding keys (claves de ocultamiento).\n\n3.11. \"APP ID\": identificador técnico generado a partir de funcionalidades criptográficas del dispositivo del Usuario (MediaDRM en Android, DeviceCheck en iOS), que resulta en un hash unidireccional. El APP ID se utiliza exclusivamente para la prevención de fraudes y el control de límites operativos, no permite la identificación personal del Usuario y no constituye un dato personal identificable en los términos de la LGPD o de legislación equivalente.\n\n3.12. \"Socios Regulados\": instituciones financieras y de pago brasileñas, debidamente autorizadas y reguladas por el Banco Central de Brasil, que participan en el procesamiento de operaciones que involucran moneda fiduciaria (PIX). Siendo estas, sin limitarse únicamente a las citadas:\n(a) PLEBIT.COM.BR Soluções em Tecnologia Ltda — CNPJ 43.375.652/0001-13;\n(b) Fits Instituição de Pagamento — CNPJ 13.203.354/0001-85;\n(c) Celcoin — CNPJ 13.935.893/0001-09;\n(d) PLEBZ INTERMEDIACAO DE PAGAMENTOS LTDA — CNPJ 45.808.899/0001-01.\n\n3.13. \"Eulen.app LLC\": sociedad constituida en San Cristóbal y Nieves (Saint Kitts and Nevis), emisora del token DEPIX y responsable de la infraestructura tecnológica de tokenización descrita en su whitepaper público.\n\n3.14. \"PIX\": sistema de pagos instantáneos instituido, regulado y operado por el Banco Central de Brasil.\n\n3.15. \"Servicios\": conjunto de funcionalidades de software puestas a disposición por Mooze al Usuario mediante la Aplicación, conforme a lo descrito en la Sección 4.\n\n3.16. \"Protocolo NITI\": protocolo descentralizado utilizado para la verificación y el enrutamiento de transacciones en la Liquid Network.\n\n3.17. \"Blinding Key\" o \"Clave de Ocultamiento\": clave criptográfica asociada a una Confidential Transaction en la Liquid Network, que permite a su poseedor visualizar los montos y tipos de activos transaccionados en esa transacción específica.\n\n3.18. \"MED\" (\"Mecanismo Especial de Devolución\"): mecanismo instituido por el Banco Central de Brasil para la devolución de valores en transacciones PIX, aplicable en casos de fraude o falla operativa, regido por la Resolución BCB aplicable y operado exclusivamente por las instituciones participantes del esquema PIX.\n\n3.19. \"Breez\" o \"Breez SDK\": kit de desarrollo de software (SDK) de terceros, utilizado por Mooze para la integración técnica con la Lightning Network.\n\n3.20. “Hodle”: servicio de terceros utilizado para funcionalidades complementarias que involucran el sistema PIX.\n\n3.21. “Infratechs Asociadas”: empresas terceras que proporcionan servicios de infraestructura tecnológica financiera utilizados por Mooze en la orquestación de sus Servicios de software, sin prestar servicios directamente a los Usuarios finales de la Aplicación y sin ningún vínculo contractual directo con el Usuario.\n\n3.22. \"FATF\": Financial Action Task Force — Grupo de Acción Financiera Internacional, organismo intergubernamental referenciado en estos Términos a efectos de la definición de VASP y la aplicación de la Recommendation 15.\n\n3.23. \"Oferta Pasiva\" o \"Reverse Solicitation\": modalidad de puesta a disposición de un servicio en la que el cliente busca al proveedor por decisión e iniciativa propias.';

  @override
  String get terms_section_4_body =>
      'Mooze pone a disposición del Usuario, mediante la Aplicación, servicios de software organizados en modalidades independientes entre sí. Cada modalidad constituye un servicio tecnológico autónomo, con objeto, funcionamiento y base contractual distintos. La utilización de una modalidad no obliga ni condiciona la utilización de las demás.\n\n4.1. SERVICIO A — ORQUESTACIÓN DE SOFTWARE PARA LA ADQUISICIÓN DE TOKENS DIGITALES\n\n4.1.1. El Servicio A consiste en la puesta a disposición, por parte de Mooze, de una interfaz de software que orquesta programáticamente la comunicación entre el dispositivo del Usuario, los Socios Regulados y la infraestructura de emisión de tokens digitales operada por Eulen.app LLC y demás Infratechs Asociadas.\n\n4.1.2. El flujo operativo del Servicio A se desarrolla conforme a lo descrito a continuación:\n(a) El Usuario, mediante la Aplicación, informa el monto en reales (BRL) que desea utilizar para la adquisición de DEPIX y genera un código QR PIX, en el cual, a través de su plataforma de inicio de la operación, proporciona todos los datos necesarios para la transacción, que pueden ser claves públicas, direcciones de wallet, montos e información general del dispositivo;\n(b) El pago PIX es recibido, procesado y liquidado íntegramente por uno de los Socios Regulados (PLEBIT.COM.BR, Fits Instituição de Pagamento, Celcoin o PLEBZ), que son las únicas entidades autorizadas a recibir y procesar recursos en moneda fiduciaria en ambas direcciones de los flujos de transacciones FIAT;\n(c) El Socio Regulado comunica los datos de liquidación del PIX a Eulen.app LLC;\n(d) Eulen.app LLC emite la cantidad correspondiente de tokens DEPIX en la Liquid Network;\n(e) El software de Mooze captura la dirección de billetera del Usuario — dirección pública derivada matemáticamente de las claves privadas bajo control exclusivo del Usuario — y transmite dicha dirección a la infraestructura de Eulen.app LLC para que los tokens DEPIX sean entregados directamente a la dirección de autocustodia del Usuario;\n(f) Los tokens DEPIX son entregados, mediante el sistema conjunto de procesamiento iniciado vía software con Eulen.app LLC, directamente vía enrutamiento programático dirigido a la dirección de autocustodia del Usuario en la Liquid Network.\n\n4.1.3. El Servicio A constituye una prestación de servicios tecnológicos de software, realizada mediante una infraestructura integrada entre Mooze, socios especializados y prestadores de servicios del ecosistema. Mooze coordina llamadas de API (application programming interface) entre el dispositivo del Usuario, los Socios Regulados, Eulen.app LLC y las Infratechs Asociadas, incluido el sistema de verificación automatizado descrito en la cláusula 4.1.4, sin adquirir titularidad, posesión beneficiaria ni control sobre los activos enrutados fuera de ámbitos programáticos predefinidos.\n\n4.1.4. El procesamiento de activos digitales en el ámbito del Servicio A involucra múltiples capas de verificación técnica y operativa realizadas por sistemas integrados de socios y prestadores de servicios especializados. La conclusión del procesamiento puede derivar de procedimientos de análisis conjunto que, según la naturaleza y las características de la operación, se rigen por las siguientes características:\n(a) El procesamiento se rige por sistemas automatizados integrados, cuyos criterios son determinados por participantes del ecosistema tecnológico; los desenlaces posibles son: (i) conclusión de la operación, con entrega de los activos a la dirección de autocustodia del Usuario; o (ii) reversión de la operación, con retorno de los activos a Eulen.app LLC y comunicación del reembolso del pago PIX a los Socios Regulados;\n(b) no existen destinos técnicos alternativos para los activos además de los descritos en (a)(i) y (a)(ii) — la estructura del sistema no admite desvíos;\n(c) los sistemas automatizados integrados no admiten intervención discrecional en operaciones individuales;\n(d) Mooze no adquiere, en ningún momento, titularidad beneficiaria (beneficial ownership), derecho real, derecho de uso, goce o disposición sobre los tokens en tránsito;\n(e) los tokens en tránsito no son comingled (mezclados) con activos de Mooze, ni utilizados como respaldo, garantía o reserva para ninguna obligación de Mooze;\n(f) la operación de entrega constituye un handoff atómico (atomic handoff): hasta el momento inmediatamente anterior a la liberación al Usuario, los tokens permanecen bajo control técnico programático con destino predefinido a la propia operación;\n(g) el mantenimiento técnico del sistema antifraude (corrección de defectos, actualización de reglas programáticas, calibración de thresholds) constituye desarrollo de software y no configura intervención discrecional sobre operaciones individuales.\n\n4.1.5. Las operaciones en el ámbito del Servicio A pueden ser sometidas a procedimientos de verificación realizados por sistemas automatizados integrados de socios del ecosistema tecnológico. La duración y la metodología de los procedimientos de verificación son determinadas por dichos sistemas automatizados, y pueden resultar en un procesamiento inmediato o en un análisis adicional por un período variable según la naturaleza y las características de la operación. Durante el procesamiento:\n(a) los activos permanecen en tránsito automatizado, sin comingling con activos de otras operaciones y sin fungibilidad con el patrimonio de Mooze;\n(b) Mooze no ejerce, ni puede ejercer, uso, goce, préstamo, inversión, rehipotecación ni ninguna forma de aprovechamiento económico sobre los tokens en transición;\n(c) vencido el período de verificación sin señalamiento de inconsistencia, los activos son liberados automáticamente a la dirección de autocustodia del Usuario;\n(d) el procesamiento transitorio no constituye custodia, guarda, depósito ni administración de activos en nombre del Usuario, dado que (i) no deriva de un acuerdo de guarda o depósito con el Usuario, sino de un procedimiento técnico del ecosistema aplicado vía ruta de procesamiento para la entrega, y (ii) en ningún momento Mooze adquiere titularidad beneficiaria ni poder discrecional sobre los activos.\n\n4.1.6. Las operaciones pueden ser revertidas cuando sistemas automatizados integrados o Socios Regulados detecten señales de riesgo, inconsistencias técnicas o requisitos regulatorios aplicables (incluido el MED). En ese caso, los activos digitales son revertidos a Eulen.app LLC vía blockchain dentro del tiempo de procesamiento de las respectivas redes utilizadas. El procesamiento del reembolso del pago PIX en moneda fiduciaria es responsabilidad exclusiva de los Socios Regulados, bajo la jurisdicción y regulación del Banco Central de Brasil, y puede tardar hasta 7 (siete) días corridos contados en promedio desde el inicio de la operación. El plazo adicional entre la reversión del proceso de los tokens a Eulen.app LLC y la conclusión del reembolso PIX se refiere exclusivamente al tiempo de procesamiento del sistema bancario brasileño por los Socios Regulados, período durante el cual Mooze no posee ningún token ni recurso financiero relacionado con la operación.\n\n4.1.7. El procesamiento del pago PIX, incluida la verificación de identidad del pagador (KYC), la prevención del lavado de dinero (AML), el cumplimiento de la \"Travel Rule\" en transferencias cross-border de activos virtuales en eventos de triggers de montos regulados y demás obligaciones regulatorias ante el Banco Central de Brasil, el Consejo de Control de Actividades Financieras (COAF) y la Receita Federal de Brasil, es responsabilidad exclusiva de los Socios Regulados y demás VASPs intervinientes, dentro de los límites de sus respectivas actividades.\n\n4.1.8. La emisión de tokens DEPIX es responsabilidad exclusiva de Eulen.app LLC y del proyecto depix.info, que operan de forma independiente de Mooze. Mooze no garantiza la paridad, la liquidez, el respaldo, la solvencia ni la continuidad de la operación del DEPIX, ni Mooze representa ni responde por las operaciones relacionadas con el DEPIX, con Eulen.app LLC y sus asociaciones contractuales.\n\n4.1.9. El Servicio A constituye una prestación de servicio de software (SaaS), y no configura: (a) servicio financiero; (b) operación de exchange; (c) intermediación financiera; (d) transmisión de valores; (e) prestación de servicios de activos virtuales (VASP) en los términos de la Banking (Amendment) Act, 2020 (RMI) o de leyes regulatorias del territorio brasileño; (f) ninguna actividad sujeta a regulación financiera, bancaria o de seguros.\n\n4.2. SERVICIO B — INTERFAZ PARA PROTOCOLO DESCENTRALIZADO DE CONVERSIÓN ENTRE UNIDADES DIGITALES\n\n4.2.1. El Servicio B consiste en la puesta a disposición, por parte de Mooze, de una interfaz de software que permite al Usuario interactuar con el protocolo SideSwap para la ejecución de atomic swaps entre activos digitales en la Liquid Network, así como, cuando corresponda, con el Breez SDK para el acceso a la Lightning Network.\n\n4.2.2. El Servicio B es enteramente independiente del Servicio A. La utilización de un Servicio no implica ni obliga a la utilización del otro.\n\n4.2.3. El flujo operativo del Servicio B se desarrolla conforme a lo descrito a continuación:\n(a) El Usuario, desde su billetera autocustodial en la Aplicación, inicia voluntariamente una solicitud de conversión entre activos digitales (por ejemplo, DEPIX a L-BTC);\n(b) El software de Mooze presenta al Usuario una interfaz gráfica para la interacción con el protocolo SideSwap (o Breez SDK, cuando corresponda);\n(c) El atomic swap se ejecuta directamente en la Liquid Network (o en la Lightning Network, cuando corresponda), mediante el protocolo correspondiente, entre el Usuario y la liquidez disponible en el protocolo;\n(d) Mooze no participa como contraparte, custodio, formador de mercado ni proveedor de liquidez en ninguna etapa del atomic swap;\n(e) La conversión ocurre de forma peer-to-peer, directamente en la blockchain o sidechain, garantizada criptográficamente por el mecanismo de atomic swap — no existe, en ningún momento, un intermediario que posea ambos lados de la operación.\n\n4.2.4. La función de Mooze en el Servicio B es análoga a la de un navegador de internet (web browser) que provee acceso a un sitio web: Mooze proporciona la interfaz de software para que el Usuario interactúe con un protocolo descentralizado, sin participar en la ejecución del protocolo en sí.\n\n4.2.5. El protocolo SideSwap es público, de código abierto y opera de forma descentralizada en la Liquid Network. El Breez SDK es software de terceros, público, utilizado para el acceso a la Lightning Network. Mooze no controla, opera, administra, gobierna ni mantiene ninguno de estos protocolos o SDKs.\n\n4.2.6. El Servicio B no constituye actividad de corretaje, exchange, intermediación financiera, cambio, negociación, formación de mercado ni liquidación de activos. Constituye exclusivamente la prestación de una interfaz de software para el acceso a protocolos descentralizados.\n\n4.2.7. Mooze no garantiza: (a) la disponibilidad de liquidez en los protocolos utilizados; (b) la ejecución exitosa de atomic swaps; (c) las tasas de conversión aplicadas por los protocolos; (d) la continuidad operativa de los protocolos o SDKs de terceros.\n\n4.2.8. Para el acceso a la Lightning Network, Mooze pone a disposición la integración técnica con el Breez SDK público, sujeta a los mismos términos aquí descritos para SideSwap.\n\n4.2.9. Cuando el Usuario selecciona, por decisión propia y voluntaria, un activo digital final distinto del DEPIX (por ejemplo, L-BTC), el software de Mooze orquesta secuencialmente la ejecución del Servicio A (adquisición de DEPIX) seguida del Servicio B (conversión de DEPIX al activo seleccionado vía protocolo descentralizado Sideswap). La conversión es ejecutada íntegramente por el protocolo descentralizado. Mooze se limita a orquestar las llamadas de software necesarias para que el activo final se encuentre disponible vía dirección de autocustodia del Usuario. El Usuario reconoce que esta orquestación secuencial constituye una prestación de servicio de software (SaaS) automatizado y no configura actividad de cambio de responsabilidad de Mooze, corretaje, intermediación financiera ni actividad de VASP, en razón de la ejecución exclusiva vía protocolo Sideswap.\n\n4.3. MODO COMERCIANTE\n\n4.3.1. La Aplicación pone a disposición una funcionalidad denominada \"Modo Comerciante\", que permite al Usuario recibir pagos vía PIX directamente en su billetera autocustodial en la Aplicación, tanto de terceros pagadores como en forma de autopagos.\n\n4.3.2. El Modo Comerciante utiliza la misma infraestructura tecnológica descrita en el Servicio A (cláusula 4.1), aplicándose íntegramente las mismas disposiciones relativas a la naturaleza del servicio, a las responsabilidades de los Socios Regulados y a la ausencia de custodia por parte de Mooze.\n\n4.3.3. El Modo Comerciante constituye una funcionalidad de software, y no configura servicio de adquirencia, subadquirencia, acreditación, esquema de pago, gateway de pago ni ningún servicio financiero regulado. El código QR de pago PIX es generado por el propio Usuario-comerciante mediante la Aplicación, utilizando la infraestructura de los Socios Regulados. Mooze no participa, intermedia, conoce, valida ni avala la relación comercial subyacente entre el Usuario-comerciante y el pagador. El pagador realiza un pago PIX convencional al Socio Regulado, sin ninguna interacción, vínculo contractual ni comunicación directa con Mooze.\n\n4.3.4. Los pagos recibidos a través del Modo Comerciante están sujetos a procedimientos de verificación realizados por sistemas de socios y prestadores de servicios integrados. La conclusión del procesamiento puede requerir períodos variables, desde minutos hasta varios días, según los procedimientos aplicables determinados por cada participante de la cadena de procesamiento.\n\n4.3.5. Los pagos pueden ser revertidos cuando sistemas integrados de análisis detecten inconsistencias técnicas, requisitos regulatorios u otras condiciones que resulten en la no conclusión de la operación. La reversión será procesada por los prestadores de servicios responsables del flujo original. El Usuario que utilice el Modo Comerciante NO deberá entregar producto o servicio al pagador antes de la confirmación final del pago mediante las funciones de seguimiento disponibles en la Aplicación.\n\n4.3.6. Cualesquiera perjuicios, daños o conflictos derivados de la entrega de un producto o servicio antes de la confirmación final del procesamiento del pago son responsabilidad exclusiva del Usuario-comerciante, sin que corresponda responsabilidad alguna a Mooze, a los Socios Regulados ni a las Infratechs Asociadas.\n\n4.3.7. El Usuario que utilice el Modo Comerciante se responsabiliza íntegramente, en la esfera civil, tributaria y penal, por las operaciones realizadas mediante la Aplicación, incluidas las operaciones realizadas por terceros que utilicen el dispositivo bajo su tutela física.\n\n4.3.8. Las dudas operativas sobre pagos deben dirigirse al soporte de Mooze vía suporte@mooze.app.\n\n4.4. NATURALEZA DEL ECOSISTEMA TECNOLÓGICO INTEGRADO\n\n4.4.1. Los Servicios puestos a disposición por Mooze operan en un ecosistema tecnológico complejo que involucra múltiples prestadores de servicios, infraestructuras de terceros, protocolos descentralizados y sistemas integrados.\n\n4.4.2. La ejecución de operaciones en el ámbito de los Servicios involucra, de forma no exhaustiva: (a) infraestructura de software desarrollada por Mooze; (b) sistemas de socios y prestadores especializados; (c) infraestructuras de los Socios Regulados; (d) protocolos blockchain públicos; (e) sistemas de análisis y verificación operados conjuntamente por participantes del ecosistema.\n\n4.4.3. Mooze no posee control exclusivo sobre la totalidad de los componentes, sistemas y procesos involucrados en la ejecución de los Servicios. Las decisiones sobre procesamiento, aprobación, plazo, reversión o no realización de operaciones pueden derivar de sistemas automatizados, procedimientos de terceros, requisitos regulatorios o condiciones técnicas aplicadas por cualquier participante del ecosistema.\n\n4.4.4. El Usuario reconoce que la prestación de los Servicios constituye una coordinación tecnológica entre múltiples agentes, y no configura una relación unilateral ni un servicio prestado exclusivamente por Mooze. Mooze actúa como proveedora de componentes de integración de software dentro de un ecosistema más amplio.';

  @override
  String get terms_section_5_body =>
      '5.1. La Aplicación opera bajo un modelo de autocustodia integral. Las claves privadas y frases semilla se generan y almacenan exclusivamente en el dispositivo del Usuario, y son técnicamente inaccesibles para Mooze.\n\n5.2. Mooze no tiene, en ningún momento ni bajo ninguna circunstancia, acceso, conocimiento, posesión, control, copia, respaldo (backup), custodia ni capacidad técnica de reconstrucción de las claves privadas, frases semilla o contraseñas del Usuario.\n\n5.3. El Usuario es el único y exclusivo responsable de la guarda, seguridad e integridad de sus claves privadas, frases semilla y contraseñas. La pérdida de estos elementos resulta en la pérdida permanente e irreversible del acceso a los activos digitales almacenados en la billetera.\n\n5.4. Mooze no posee capacidad técnica para recuperar, restaurar, acceder, transferir o recrear activos digitales del Usuario en caso de pérdida de las claves privadas o frases semilla. Las solicitudes en ese sentido son técnicamente imposibles de atender.\n\n5.5. Las direcciones de billetera del Usuario y las claves públicas se derivan matemáticamente, mediante un algoritmo criptográfico determinístico, de sus claves privadas. Mooze utiliza estos datos exclusivamente como parámetro técnico de enrutamiento automatizado durante la ejecución de los Servicios, transmitiéndolos vía infraestructura para la entrega directa de los activos al Usuario.\n\n5.6. El Usuario reconoce que la autocustodia es el pilar estructural del modelo de Mooze y un elemento determinante de su encuadre jurídico como no VASP. Cualquier intento de eludir el modelo de autocustodia (por ejemplo, exigir a Mooze la guarda de claves, la custodia de activos o la recuperación discrecional de frases semilla) es incompatible con la naturaleza del Servicio, no será atendido.';

  @override
  String get terms_section_6_body =>
      '6.1. GUARDA DE CONTRASEÑAS Y FRASES SEMILLA\n\n6.1.1. El Usuario es íntegra y exclusivamente responsable de la creación, el almacenamiento y la protección de sus contraseñas, claves privadas y frases semilla.\n\n6.1.2. El Usuario debe almacenar su frase semilla en un lugar seguro, preferentemente offline (en soporte físico como papel, acero grabado o dispositivo dedicado), y nunca compartirla con terceros, incluso con Mooze o cualquier persona que se presente como representante de Mooze.\n\n6.1.3. Mooze NUNCA solicita al Usuario, por ningún medio de comunicación (correo electrónico, Telegram, teléfono, redes sociales, anuncios, chat in-app), sus claves privadas, frases semilla o contraseñas. Cualquier solicitud en ese sentido debe ser considerada un intento de fraude y reportada al soporte oficial vía suporte@mooze.app.\n\n6.1.4. El usuario es el único responsable de la verificación de legitimidad en casos de comunicación o intentos de phishing, comunicación vía canales homógrafos que se hagan pasar por Mooze; con ese conocimiento a través de estos términos, se orienta que, ante comunicados con dominio homógrafo o sospechoso similar al de Mooze, el usuario debe contactar reenviando los contactos o mensajes sospechosos (véase la sección 6.1.3.) a suporte@mooze.app para asistencia y certificación; Mooze mantiene comunicación con los clientes exclusivamente vía el dominio mooze.app.\n\n6.2. CONSECUENCIAS DE LA PÉRDIDA DE ACCESO\n\n6.2.1. La pérdida de la frase semilla implica la pérdida permanente e irreversible del acceso a todos los activos digitales almacenados en la billetera asociada.\n\n6.2.2. Mooze no puede restaurar, recuperar ni recrear el acceso a la billetera del Usuario en caso de pérdida de la frase semilla.\n\n6.2.3. El Usuario reconoce y acepta que la autocustodia implica responsabilidad íntegra y exclusiva sobre sus activos digitales, incluido el riesgo de pérdida total y definitiva por acto u omisión e impericia propios en relación con las tecnologías Blockchain y las criptomonedas.\n\n6.2.4. El usuario, al desinstalar la aplicación de Mooze, rotar datos vía plataformas de acceso a los servicios vía Mooze, rotar billeteras, frases semilla en el mismo aparato o en aparatos diferentes, queda consciente de la posibilidad de pérdida de datos, como el almacenamiento de historiales blockchain, historiales de pagos vía procesadoras asociadas, la posibilidad de pérdida de evaluación sobre scores internos de reputación de usuario vía sistemas y servicios de Mooze (score y límite de transacciones relacionados con transacciones bancarias vía socios regulados) y cualesquiera datos, no limitados a estos, que se guarden localmente para privacidad y seguridad; estas acciones pueden derivar en estas consecuencias, y el usuario declara aquí estar completamente consciente de las consecuencias de dichas acciones.\n\n6.3. SEGURIDAD DEL DISPOSITIVO Y FUENTE DE OBTENCIÓN DE LOS SERVICIOS\n\n6.3.1. El Usuario es responsable de la seguridad del dispositivo móvil utilizado para acceder a la Aplicación, lo que incluye: (a) mantener el sistema operativo actualizado; (b) utilizar autenticación biométrica o una contraseña segura del dispositivo; (c) protegerse contra malware y aplicaciones de origen no confiable; (d) abstenerse de realizar root, jailbreak o utilizar emuladores; el usuario puede descargar la aplicación vía tiendas autorizadas oficiales mediante la identificación de Mooze o a través de fuentes como su Github oficial (github.com/mooze-labs), fuentes que ambas poseen formas de verificación de autenticidad de la fuente de servicios y aplicaciones, como la verificación de autenticidad de la aplicación y su integridad vía verificaciones de ID hash en los repositorios públicos; Mooze no se responsabiliza por ningún problema derivado de usuarios que usen fuentes de descarga de la aplicación o fuentes de servicios adulteradas y/o fraudulentas, ni por perjuicios derivados de la no verificación de la fuente de servicios u obtención de aplicaciones; el usuario consiente aquí que puede valerse de la verificación vía el Github oficial de Mooze y de los métodos seguros de seguridad de las tiendas oficiales disponibles.\n\n6.3.2. Mooze no se responsabiliza por pérdidas derivadas del compromiso del dispositivo del Usuario, incluida la infección por malware, el acceso no autorizado al dispositivo, la interceptación de datos por terceros o el uso de dispositivos modificados.';

  @override
  String get terms_section_7_body =>
      '7.1. La utilización de los Servicios está sujeta a tarifas de procesamiento y tecnología (\"Tarifa de Servicio\" o \"Tarifa de Servicio de Software\") cobradas en razón de la operación del ecosistema tecnológico descrito en la Sección 4.\n\n7.2. Las Tarifas de Servicio remuneran a los prestadores de infraestructura tecnológica involucrados en la operación, incluyendo, entre otros: desarrollo y mantenimiento de software, integración de sistemas, procesamiento de operaciones, infraestructura de red, seguridad y demás servicios técnicos necesarios para el funcionamiento del ecosistema.\n\n7.3. La Tarifa de Servicio de Software se calcula como un porcentaje del valor de la operación y se deduce del monto de activos digitales entregados al Usuario. El porcentaje vigente se muestra al Usuario en la pantalla de confirmación de la operación, antes de su ejecución, y también se divulga en los menús informativos de la Aplicación.\n\n7.4. Mooze se reserva el derecho de modificar los porcentajes de la Tarifa de Servicio de Software en cualquier momento, mediante actualización en la Aplicación o necesidades de vinculación referencial con cotizaciones de Bitcoin (ejemplo: las tarifas de red Bitcoin Liquid y referenciales similares en Bitcoin pueden sufrir ajustes debido a la cotización fluctuante). La continuidad de la utilización de la Aplicación después de la modificación constituye la aceptación de los nuevos porcentajes o necesidades de valores referenciales no fijados.\n\n7.5. La Tarifa de Servicio de Software constituye una remuneración por servicio de software (SaaS), de naturaleza análoga a las tarifas cobradas por plataformas tecnológicas por la utilización de sus servicios. No constituye una tarifa financiera, comisión de corretaje, tipo de cambio, spread cambiario ni cargo financiero de ninguna naturaleza.\n\n7.6. Los Socios Regulados, los protocolos descentralizados (SideSwap, Breez, Lightning) y las Infratechs Asociadas pueden aplicar sus propias tarifas, spreads, cargos o costos de red, independientes de la Tarifa de Servicio de Software de Mooze, sobre los cuales Mooze no ejerce control ni tiene responsabilidad. Mooze informa estos traslados al Usuario en la pantalla de confirmación de la operación de forma fija o fluctuante en la plataforma utilizada.\n\n7.7. Los costos de minería y las tarifas de red (network fees) relativos a transacciones en las redes Bitcoin, Liquid Network o Lightning Network son responsabilidad del Usuario e independientes de la Tarifa de Servicio de Software. Las tarifas de red incurridas durante la ejecución de los Servicios por los Socios Regulados, las Infratechs Asociadas o los protocolos utilizados podrán ser trasladadas al Usuario, sumándose a la Tarifa de Servicio de Software, conforme se muestre en la pantalla de confirmación antes de la ejecución.';

  @override
  String get terms_section_8_body =>
      '8.1. Los valores de referencia mostrados en la Aplicación para activos digitales (Bitcoin, L-BTC, DEPIX, L-USDT y otros) se obtienen de fuentes públicas de mercado y sirven exclusivamente como referencia informativa.\n\n8.2. Mooze no garantiza la exactitud, la precisión ni la actualización en tiempo real de los precios mostrados. La variación de precio entre el momento de la visualización y el momento de la ejecución de una operación es inherente al funcionamiento de los mercados de activos digitales.\n\n8.3. La visualización de precios en la Aplicación: (a) no constituye oferta, oferta pública, recomendación, asesoramiento de inversión, análisis de valores mobiliarios ni garantía de valor; (b) no configura una oferta pública de valores mobiliarios en los términos de la Ley n.º 6.385/76 o de legislación equivalente; (c) no se califica como \"investment advice\" ni \"solicitation\" en los términos de las regulaciones de los Estados Unidos, la Unión Europea, el Reino Unido o cualquier otra jurisdicción.\n\n8.4. El Usuario reconoce que los activos digitales están sujetos a alta volatilidad y que puede sufrir pérdidas significativas de valor. Mooze no se responsabiliza por pérdidas derivadas de la variación de precios.';

  @override
  String get terms_section_9_body =>
      '9.1. Mooze proporciona la Aplicación y los Servicios \"en el estado en que se encuentran\" (as is) y \"según disponibilidad\" (as available), sin garantías de ninguna naturaleza, expresas o implícitas, incluidas, sin limitación, garantías de comerciabilidad, idoneidad para un propósito específico o no infracción.\n\n9.2. Mooze no será responsable por:\n(a) pérdidas de activos digitales derivadas de la pérdida, el compromiso o el uso indebido de claves privadas, frases semilla o contraseñas por parte del Usuario;\n(b) pérdidas derivadas del compromiso del dispositivo del Usuario y de la utilización de una Plataforma falsa (homógrafa / dominio falso) o de una aplicación adulterada o descargada de una fuente no oficial;\n(c) indisponibilidad, fallas, retrasos, forks, reorganizaciones o interrupciones en la Liquid Network, en la red Bitcoin, en la Lightning Network o en cualquier otra red blockchain o sidechain;\n(d) fallas, indisponibilidad o retrasos en los servicios prestados por los Socios Regulados, por Eulen.app LLC, por el proyecto depix.info, por el protocolo SideSwap, por el Breez SDK o por cualesquiera proveedores de infraestructura de terceros;\n(e) actos de fraude, phishing, ingeniería social, SIM swap o cualquier forma de ataque dirigido al Usuario por terceros (incluida la obtención de una aplicación o servicio de software fraudulento cuyo uso el usuario consintió sin verificación de la fuente, como se comenta en el ítem 6.3), incluso mediante comunicación engañosa, uso de contactos de correo electrónico homógrafos, dominios semejantes al dominio oficial de Mooze, aplicaciones adulteradas, perfiles falsos en redes sociales o mensajeros, y cualesquiera otras modalidades de ataque dirigidas al Usuario, cuya prevención no está bajo el control de Mooze;\n(f) errores en la introducción de direcciones de billetera por parte del Usuario, que resulten en el envío de activos digitales a direcciones incorrectas; fallas de envío o recepción de activos en plataformas y servicios de terceros; rechazo de activos por servicios de terceros; fallas en contratos inteligentes en cualesquiera redes blockchain iniciados directa o indirectamente por el Usuario mediante su autocustodia; utilización de tarifas de red (fees) insuficientes que ocasionen la no minería o el retraso de la transacción; utilización de los Servicios vía PIX, por terceros, para actividades dolosas o ilícitas, no obstante la existencia de sistemas antifraude conjuntos — casos en los cuales Mooze no se responsabiliza, por no intermediar, avalar ni validar la relación subyacente entre el Usuario-comerciante y el pagador;\n(g) cambios regulatorios que afecten la disponibilidad de los Servicios en determinada jurisdicción, incluida la interrupción o discontinuación total en respuesta a exigencias legales sobrevinientes;\n(h) variación en el valor de los activos digitales;\n(i) decisiones de inversión tomadas por el Usuario con base en información mostrada en la Aplicación o en cualquier otro material de Mooze;\n(j) daños indirectos, incidentales, consecuenciales, punitivos, lucro cesante, pérdida de oportunidad, pérdida de datos o pérdida reputacional.\n\n9.2.1. Mooze no se responsabiliza por: (i) decisiones tomadas por sistemas programáticos automatizados participantes del ecosistema; (ii) plazos de procesamiento determinados por infraestructuras de terceros o Socios Regulados; (iii) criterios de análisis aplicados por prestadores de servicios especializados; (iv) reversiones solicitadas por instituciones financieras, Socios Regulados o autoridades reguladoras.\n\n9.3. Mooze no se responsabiliza por ninguna obligación tributaria, fiscal, regulatoria, laboral o legal del Usuario derivada de la posesión, utilización, conversión, enajenación, recepción o movimiento de activos digitales. La responsabilidad por el cumplimiento de las obligaciones tributarias — incluidas, cuando corresponda, cualesquiera instrucciones normativas u obligaciones accesorias relacionadas con criptoactivos y/o la declaración de rendimientos conforme a su legislación de residencia fiscal — corresponde íntegramente al Usuario, incluida la responsabilidad de monitorear sus propias transacciones onchain para cumplir obligaciones de carácter personal y propio.\n\n9.4. La Aplicación puede operar en versión BETA, y puede coexistir con versiones de release estable por tiempo determinado. El Usuario acepta que, durante el período BETA, pueden ocurrir defectos, inestabilidades o interrupciones, y acepta todos los riesgos derivados.\n\n9.5. Las frases semilla generadas en la Aplicación son compatibles con el estándar abierto BIP39 y con la Liquid Network. En caso de indisponibilidad crítica de la Aplicación, discontinuación de los Servicios o cese de las actividades de Mooze, el Usuario podrá recuperar el acceso a sus activos digitales importando sus frases semilla en cualquier software de billetera compatible con la red correspondiente (por ejemplo, la Blockstream App para la Liquid Network y la red Bitcoin onchain, la cual deriva automáticamente todos los saldos en posesión del usuario y sus historiales blockchain). Esta previsión constituye una garantía estructural de la autocustodia y un elemento integrante del modelo no custodial de Mooze.';

  @override
  String get terms_section_10_body =>
      '10.1. Mooze implementa mecanismos de seguridad a nivel de software para la prevención de fraudes, que incluyen:\n(a) vinculación del APP ID (identificador técnico del dispositivo) a las operaciones realizadas;\n(b) sistema de scoring por niveles de riesgo;\n(c) límites progresivos por operación según el historial del APP ID;\n(d) detección de patrones anómalos (smurfing, bursting, autopagos coordinados, uso de múltiples dispositivos para una misma operación, uso de emuladores, uso de dispositivos modificados).\n\n10.2. Las medidas antifraude de Mooze son de naturaleza exclusivamente tecnológica, aplicadas al flujo de software, y no sustituyen las obligaciones de prevención del lavado de dinero (AML), de identificación de clientes (KYC) y de la \"Travel Rule\" de los Socios Regulados y demás VASPs intervinientes.\n\n10.3. Los Socios Regulados son los únicos responsables del cumplimiento de las obligaciones de AML y KYC ante el Banco Central de Brasil, el COAF y demás autoridades competentes, en los términos de la Ley n.º 9.613/1998, de la Ley n.º 14.478/2022 y de la reglamentación aplicable o demás leyes futuras que lleguen a ser accesorias.';

  @override
  String get terms_section_11_body =>
      '11.1. Mooze se reserva el derecho de suspender, limitar o cancelar el acceso de un APP ID a los Servicios, con o sin aviso previo, en las siguientes hipótesis:\n(a) detección de un patrón indicativo de fraude, actividad ilícita o intento de abuso de los Servicios;\n(b) utilización de dispositivos comprometidos, rooteados, con jailbreak, emuladores o herramientas de manipulación;\n(c) intento de eludir los mecanismos de seguridad, antifraude, límites operativos de la Aplicación, intentos de sabotaje o ataques a la infraestructura de Mooze;\n(d) patrones indicativos de utilización de los Servicios para lavado de dinero, financiamiento del terrorismo, sanciones o cualquier finalidad ilícita;\n(e) solicitud fundamentada de autoridad competente o determinación judicial válida;\n(f) utilización desde una jurisdicción restringida en los términos de la cláusula 12.1(a).\n\n11.2. La suspensión del acceso afecta exclusivamente la capacidad del APP ID de iniciar nuevas operaciones que utilicen conexiones al sistema PIX de los socios regulados mediante la Aplicación. Los activos digitales en autocustodia del Usuario permanecen íntegramente bajo su control, dado que están almacenados en su propia billetera y son accesibles mediante su frase semilla en cualquier software de billetera compatible con la red correspondiente.\n\n11.3. Mooze cooperará con las autoridades competentes mediante determinación judicial válida, observadas las limitaciones técnicas inherentes al modelo autocustodial (Mooze no posee acceso a claves privadas, frases semilla ni activos digitales del Usuario). La cooperación de Mooze se limita al suministro de los datos efectivamente bajo su posesión técnica (APP ID, direcciones públicas, datos de transacción, blinding keys), en los términos de la Sección 5 de la Política de Privacidad.\n\n11.4. Los procedimientos de MED son procesados por los Socios Regulados, entidades participantes del sistema PIX. Mooze colabora tecnológicamente con los Socios Regulados, proporcionando información de APP ID y datos de transacción cuando le sea solicitada, pero no opera como participante del sistema PIX.';

  @override
  String get terms_section_12_body =>
      '12.1. El Usuario declara, garantiza y asume, de forma expresa e informada, que:\n(a) utiliza los Servicios de conformidad con la legislación aplicable en su jurisdicción de domicilio y residencia. El Usuario declara no ser residente, domiciliado, ciudadano, nacional ni \"US Person\" en los términos de la Regulation S (SEC), ni residente, nacional o ciudadano de: (i) los Estados Unidos de América y sus territorios; (ii) el Reino Unido; (iii) los Estados Miembros de la Unión Europea y del Espacio Económico Europeo; (iv) jurisdicciones que figuren en las listas de sanciones de la OFAC (U.S. Office of Foreign Assets Control), en las sanciones del Consejo de Seguridad de las Naciones Unidas, en las sanciones de la Unión Europea o del Reino Unido; (v) jurisdicciones clasificadas por el FATF como High-Risk Jurisdictions Subject to a Call for Action; Mooze podrá hacer uso de medios de verificación de regionalidad para cumplir dichas verificaciones, de lo cual el usuario queda consciente y de acuerdo. En caso de que se constate, en cualquier momento, que el Usuario es residente, nacional o ciudadano de una jurisdicción restringida, el acceso del APP ID a los Servicios podrá ser suspendido o cancelado inmediatamente. La presente cláusula no extiende, en ninguna hipótesis, jurisdicción regulatoria sobre Mooze Labs LLC en relación con dichas jurisdicciones, y tiene efecto exclusivamente de filtro contractual;\n(b) los recursos utilizados en operaciones vía PIX son de origen lícito y comprobable, derivados de actividades legalmente ejercidas;\n(c) no utiliza los Servicios para lavado de dinero, financiamiento del terrorismo, evasión fiscal, evasión de sanciones, trata de personas, tráfico de estupefacientes, corrupción ni ninguna finalidad ilícita;\n(d) es el responsable exclusivo de la declaración y el pago de los tributos que incidan sobre la posesión, utilización, recepción, conversión o enajenación de activos digitales en su jurisdicción, incluido, cuando corresponda, el cumplimiento de las Instrucciones Normativas nacionales relativas a su residencia fiscal o ciudadanía actual.\n(e) debe utilizar los Servicios solo con conocimiento de las obligaciones del régimen de criptoactivos de su residencia fiscal o nacionalidad y reconoce que Mooze no se encuadra como prestadora de servicios de activos virtuales (PSAV) en los términos de la referida ley, dado que (i) no realiza custodia, intermediación, administración, negociación ni corretaje de activos virtuales en nombre o por cuenta de terceros, (ii) opera exclusivamente como proveedora de software no custodial, (iii) tiene sede fuera del territorio brasileño, en una jurisdicción extranjera;\n(f) comprende y acepta que obtuvo acceso a los Servicios por búsqueda activa y voluntaria propia (reverse solicitation), sin haber sido objeto de coerción o persuasión lingüística de ninguna naturaleza iniciada por Mooze;\n(g) comprende y acepta los riesgos inherentes a la tecnología blockchain, incluidos la volatilidad, el riesgo regulatorio, el riesgo de forks, el riesgo tecnológico y el riesgo de pérdida total.\n\n12.2. Mooze no presta servicios de consultoría tributaria, fiscal o jurídica. El Usuario debe buscar orientación profesional independiente para el cumplimiento de sus obligaciones legales.\n\n12.3. Mooze no realiza, en nombre del Usuario, declaraciones fiscales, informes de operaciones, informes de rendimientos ni comunicaciones a ninguna autoridad tributaria. El Usuario es el único responsable de dichas obligaciones.\n\n12.4. Mooze no presta Servicios a personas expuestas políticamente (PEPs) sujetas a restricciones específicas de jurisdicciones sancionadoras, por lo que el Usuario debe declararse adecuadamente y abstenerse de utilizar los Servicios en violación de dichas restricciones.';

  @override
  String get terms_section_13_body =>
      '13.1. Estos Términos se rigen exclusivamente por las leyes de la República de las Islas Marshall, incluidas, en especial, la Associations Law (Título 52, MIRC) y la Banking (Amendment) Act, 2020 (P.L. 2020-61).\n\n13.2. Mooze Labs LLC es una entidad regularmente constituida en la República de las Islas Marshall y opera desde dicha jurisdicción. Mooze NO posee establecimiento permanente, filial, sucursal, oficina de representación, agencia, apoderado ni ninguna forma de presencia física, operativa o jurídica en Brasil ni en ninguna otra jurisdicción, excepto en la jurisdicción de constitución.\n\n13.3. La relación entre Mooze y los Socios Regulados se rige por contratos internacionales independientes, los cuales no crean ningún vínculo societario, relación de representación, agencia, mandato, apoderamiento, consorcio ni responsabilidad solidaria entre Mooze y dichos socios.\n\n13.4. La eventual utilización de los Servicios por un Usuario domiciliado en Brasil no implica, por sí sola, el sometimiento de Mooze a la jurisdicción brasileña, en razón del carácter de Oferta Pasiva y de la ausencia de establecimiento en el país, observados los límites de las leyes imperativas aplicables.';

  @override
  String get terms_section_14_body =>
      '14.1. Cualquier disputa, controversia o reclamación derivada de estos Términos, o relacionada con ellos, será resuelta, a exclusivo criterio de Mooze:\n(a) por los tribunales competentes de la República de las Islas Marshall; o\n(b) mediante arbitraje internacional conducido conforme al Reglamento de Arbitraje de la CNUDMI (UNCITRAL — Comisión de las Naciones Unidas para el Derecho Mercantil Internacional), por árbitro único, en idioma inglés, con sede del arbitraje a ser definida por Mooze.\n\n14.2. El Usuario renuncia a cualquier fuero distinto de los indicados en la cláusula 14.1, excepto cuando la renuncia esté prohibida por una ley imperativa de su jurisdicción de domicilio.\n\n14.3. Antes de iniciar cualquier procedimiento formal, el Usuario deberá enviar una notificación por escrito a Mooze con los datos completos obtenidos de la aplicación o Plataforma Mooze, por el canal indicado en la Sección 19, describiendo detalladamente la necesidad. Las partes realizarán esfuerzos de buena fe para una resolución amistosa en el plazo de 30 (treinta) días corridos a partir de la recepción de la notificación.\n\n14.4. En caso de arbitraje, cada parte asumirá sus propios costos y honorarios, y los costos administrativos del arbitraje serán soportados por la parte vencida, en la medida en que lo permita el Reglamento UNCITRAL.';

  @override
  String get terms_section_15_body =>
      '15.1. Todo el software, código fuente, diseño, interfaz gráfica, marcas, logotipos, nombres comerciales, contenido editorial y documentación de la Aplicación son de propiedad exclusiva de Mooze Labs LLC o de sus licenciantes, salvo cuando se pongan expresamente a disposición como código abierto en el repositorio oficial de Mooze en GitHub. Lo que no se ponga expresamente a disposición como código abierto permanece protegido por la legislación aplicable de propiedad intelectual.\n\n15.2. La utilización de la Aplicación no confiere al Usuario ningún derecho de propiedad intelectual sobre la Aplicación o sus componentes, salvo los derechos limitados de uso personal derivados de estos Términos.\n\n15.3. Se prohíbe la reproducción, modificación, distribución, ingeniería inversa, descompilación, desensamblaje o creación de obras derivadas de la Aplicación sin autorización expresa y por escrito de Mooze, con excepción de lo que se ponga expresamente a disposición como código abierto en el repositorio oficial de Mooze y se utilice en los términos de la licencia allí indicada.\n\n15.4. El código fuente de la Aplicación está disponible públicamente en https://github.com/mooze-labs/mooze-client bajo los términos de la licencia allí indicada. El uso del código fuente está sujeto exclusivamente a los términos de dicha licencia, independientemente de los presentes Términos.';

  @override
  String get terms_section_16_body =>
      '16.1. INTEGRIDAD\nEstos Términos, conjuntamente con la Política de Privacidad que los acompaña, constituyen el acuerdo íntegro entre Mooze y el Usuario en relación con el objeto aquí tratado, y sustituyen cualesquiera acuerdos, entendimientos, memorandos o comunicaciones anteriores, orales o escritos.\n\n16.2. DIVISIBILIDAD\nSi cualquier disposición de estos Términos fuera declarada inválida, nula, ilegal o inexigible por un tribunal o árbitro competente, las demás disposiciones permanecerán en pleno vigor y efecto. La disposición inválida será interpretada y, de ser posible, sustituida por una disposición válida que se aproxime lo más posible a la intención original de las partes y al equilibrio económico-jurídico del contrato.\n\n16.3. RENUNCIA\nLa omisión o tolerancia de Mooze en exigir el cumplimiento de cualquier disposición de estos Términos, en una o más ocasiones, no constituirá una renuncia al derecho de exigirla posteriormente.\n\n16.4. CESIÓN\nEl Usuario no puede ceder, transferir, sublicenciar ni gravar sus derechos u obligaciones derivados de estos Términos sin autorización previa y por escrito de Mooze. Mooze puede ceder libremente sus derechos y obligaciones derivados de estos Términos a cualquier entidad afiliada, sucesora, adquirente o cesionaria, mediante notificación al Usuario por los canales oficiales.\n\n16.5. FUERZA MAYOR E ILEGALIDAD SOBREVINIENTE\nMooze no será responsable por el retraso o la imposibilidad de cumplimiento de sus obligaciones derivados de eventos fuera de su control razonable, incluidos, sin limitación:\n(a) fallas o interrupciones en la Liquid Network, en la red Bitcoin, en la Lightning Network o en cualquier red blockchain;\n(b) indisponibilidad de servicios de los Socios Regulados o de proveedores de infraestructura de terceros;\n(c) ataques cibernéticos, fallas de infraestructura de internet o de telecomunicaciones;\n(d) decisiones gubernamentales, regulatorias o judiciales, en cualquier jurisdicción, que restrinjan o hagan inviable la operación;\n(e) desastres naturales, pandemias, guerras, huelgas, disturbios civiles o estados de emergencia;\n(f) cambios legislativos o regulatorios que hagan que la prestación de los Servicios sea ilegal o inviable en determinada jurisdicción, caso en el cual Mooze podrá suspender o cancelar los Servicios en la respectiva jurisdicción sin responsabilidad adicional, observada la autocustodia de los activos del Usuario.\n\n16.6. INDEMNIZACIÓN\nEl Usuario acepta indemnizar, defender y eximir a Mooze, sus afiliadas, directores, miembros, empleados, contratistas, agentes y licenciantes de cualesquiera reclamaciones, daños, pérdidas, costos (incluidos honorarios de abogados razonables) y responsabilidades derivados de:\n(a) la utilización de los Servicios por el Usuario en disconformidad con estos Términos;\n(b) la violación de cualquier ley o reglamento aplicable por el Usuario;\n(c) reclamaciones de terceros relacionadas con actos u omisiones del Usuario;\n(d) el suministro de información falsa, inexacta u omisa por el Usuario, incluso en cuanto a declaraciones falsas sobre la no residencia en jurisdicciones restringidas y sobre el origen lícito de los recursos.\n\n16.7. DISTRIBUCIÓN DE LA APLICACIÓN\nLa distribución de la Aplicación en plataformas digitales, incluidas Google Play Store, Apple App Store y demás canales, es realizada conjuntamente por Mooze LLC, sociedad de responsabilidad limitada constituida en el Estado de Delaware, Estados Unidos, en calidad de distribuidora autorizada de Mooze Labs LLC, en los términos de un contrato de distribución independiente celebrado entre las partes. Mooze LLC (Delaware) actúa exclusivamente como distribuidora y representante a efectos de publicación en plataformas digitales, sin asumir ninguna responsabilidad de desarrollo, operación, soporte al usuario, cumplimiento regulatorio ni custodia de activos. La titularidad, el desarrollo, la operación y todas las responsabilidades legales, regulatorias y contractuales relativas a la Aplicación y a los Servicios permanecen exclusivamente en Mooze Labs LLC (República de las Islas Marshall). La relación entre Mooze Labs LLC y Mooze LLC (Delaware) no altera la naturaleza jurídica, el encuadre regulatorio, la jurisdicción aplicable ni ninguna disposición de estos Términos. El cumplimiento de las políticas de distribución de las tiendas de aplicaciones (incluidas, sin limitación, las políticas Cryptocurrency Exchanges and Software Wallets — Google Play y App Store Review Guidelines 3.1.5 — Apple) se realiza mediante la declaración de que Mooze Wallet es una billetera exclusivamente no custodial, fuera del ámbito que exige licencia VASP para su publicación.\n\n16.8. IDIOMA\nEstos Términos están redactados originalmente en portugués de Brasil. En caso de traducciones a otros idiomas, la versión en portugués prevalece ante una eventual divergencia de interpretación; todos los términos aquí redactados y presentados, principalmente en portugués brasileño, existen con el único y exclusivo fin de aclaración al público regional de LATAM, principal región donde los servicios PIX de Brasil existen con mayor alcance, y este hecho de comunicación no debe ser interpretado como intención de sede y/o ejecución de servicios de software en territorios más allá de la constitución de Mooze Labs LLC.';

  @override
  String get terms_section_17_body =>
      '17.1. La Aplicación y los Servicios están destinados exclusivamente a personas naturales con edad igual o superior a 18 (dieciocho) años.\n\n17.2. Al utilizar la Aplicación, el Usuario declara tener al menos 18 (dieciocho) años de edad y poseer plena capacidad civil para celebrar contratos vinculantes.\n\n17.3. Mooze se reserva el derecho de suspender o cancelar el acceso de cualquier Usuario respecto del cual se verifique que es menor de 18 (dieciocho) años no emancipado.\n\n17.4. La Aplicación constituye exclusivamente un software de gestión de billetera digital autocustodial e instrumentación de operaciones financieras con activos digitales, y no configura una red social, plataforma de medios sociales, servicio de mensajería, plataforma de streaming, servicio de entretenimiento, aplicación de juegos electrónicos ni ninguna modalidad de plataforma digital con funcionalidades de engagement o interacción social entre usuarios.\n\nEn razón de esta naturaleza, Mooze no se encuadra en el ámbito de aplicación de la Ley n.º 15.211/2025 (Ley de Protección de Niños y Adolescentes en el Entorno Digital — \"ECA Digital\"), cuyas obligaciones se dirigen a redes sociales, plataformas de entretenimiento, juegos electrónicos y servicios con funcionalidades adictivas o de engagement conductual. Mooze no pone a disposición, ni posee capacidad técnica de poner a disposición:\n\n(a) funcionalidades de creación, publicación o intercambio de contenido entre usuarios;\n(b) mecanismos de interacción social (me gusta, comentarios, reacciones, compartidos);\n(c) redes de contactos, seguidores, amistades o conexiones entre usuarios;\n(d) algoritmos de recomendación de contenido, feeds personalizados o scroll infinito;\n(e) chat, mensajería, comunicación directa o indirecta entre usuarios de la Aplicación;\n(f) perfiles públicos de usuarios, timelines o espacios de contenido generado por usuarios;\n(g) mecanismos de gamificación, recompensas por engagement, notificaciones conductuales o recursos diseñados para maximizar el tiempo de uso.\n\nLa utilización de los Servicios por brasileños presupone, de forma estructural e ineludible, la plena capacidad civil del Usuario, en los términos de los artículos 3º, 4º y 5º de la Ley n.º 10.406/2002 (Código Civil Brasileño), dado que los Servicios involucran la celebración de contratos vinculantes y la disposición de activos financieros — actos jurídicos que los menores no emancipados son legalmente inhábiles para practicar por cuenta propia. Este requisito estructural configura, por sí solo, un mecanismo jurídico de exclusión del público infantojuvenil incompatible con cualquier encuadre como plataforma digital sujeta a las obligaciones de la Ley n.º 15.211/2025 o a las disposiciones del Estatuto del Niño y del Adolescente (Ley n.º 8.069/1990) aplicables a servicios de entretenimiento y contenido.';

  @override
  String get terms_section_18_body =>
      '18.1. Mooze se reserva el derecho de modificar estos Términos en cualquier momento, publicando la versión actualizada en la Aplicación y en https://mooze.app/termosdeuso/, con indicación de la fecha de la nueva versión.\n\n18.2. Las modificaciones relevantes serán comunicadas al Usuario mediante la Aplicación, el canal de soporte en Telegram o comunicación vía correo electrónico, cuando esté disponible.\n\n18.3. La continuidad de la utilización de la Aplicación después de la publicación de modificaciones constituye la aceptación tácita de los Términos actualizados.\n\n18.4. El Usuario que no esté de acuerdo con las modificaciones deberá cesar la utilización de la Aplicación. Los activos digitales en autocustodia del Usuario permanecen bajo su exclusivo control y son accesibles mediante su frase semilla en cualquier software de billetera compatible.';

  @override
  String get terms_section_19_body =>
      '19.1. Para dudas, solicitudes o comunicaciones relacionadas con estos Términos, el Usuario podrá contactar a Mooze por los siguientes canales oficiales:\n(a) Correo electrónico de soporte: suporte@mooze.app\n(b) Canal de soporte en Telegram: https://t.me/+zkNS6KIDsEcyZDkx (también accesible vía https://moozeapp.keepo.bio)\n(c) FAQ automatizado vía Telegram\n\n19.2. Las notificaciones formales de naturaleza jurídica (incluidas las notificaciones de disputa en los términos de la cláusula 14.3, intimaciones, citaciones u órdenes judiciales) deben dirigirse por escrito a Mooze Labs LLC, Trust Company Complex, Ajeltake Island, Ajeltake Road, Majuro, Marshall Islands MH96960, República de las Islas Marshall, con copia al correo electrónico suporte@mooze.app, y el envío por cualesquiera otros canales o jurisdicciones no constituye citación válida.\n\n19.3. Mooze realizará esfuerzos para responder a las comunicaciones de soporte en el plazo de 2 (dos) a 10 (diez) días hábiles. Las notificaciones formales serán respondidas en los plazos aplicables de la legislación de la RMI o del arbitraje UNCITRAL, según el caso.';

  @override
  String get privacy_section_header_body =>
      'Última actualización: 18/04/2026\n\nMooze Labs LLC\nRepública de las Islas Marshall\nhttps://mooze.app';

  @override
  String get privacy_section_1_body =>
      '1.1. Mooze Labs LLC (\"Mooze\"), sociedad regularmente constituida en la República de las Islas Marshall, está comprometida con la protección de la privacidad y con la minimización de datos personales en el uso de la aplicación Mooze Wallet (\"Aplicación\").\n\n1.2. Esta Política de Privacidad (\"Política\") describe qué información se recopila, cómo se utiliza, con quién se comparte y qué derechos tiene el Usuario en relación con sus datos.\n\n1.3. Mooze adopta el principio de minimización de datos como pilar central de su operación. La Aplicación fue diseñada para funcionar sin la recopilación de datos personales identificables por parte de Mooze.\n\n1.4. Esta Política debe leerse en conjunto con los Términos de Uso de la Aplicación.';

  @override
  String get privacy_section_2_body =>
      '2.1. Todos los términos definidos en los Términos de Uso y utilizados en esta Política tienen los mismos significados atribuidos en la Sección 3 de los Términos de Uso, salvo disposición expresa en contrario en este documento.\n\n2.2. A los efectos de esta Política, se aplican adicionalmente las siguientes definiciones:\n(a) \"Datos Personales\": cualquier información relacionada con una persona natural identificada o identificable, en los términos de la Ley General de Protección de Datos (Ley n.º 13.709/2018 — LGPD) o de legislación equivalente.\n(b) \"Tratamiento\": toda operación realizada con Datos Personales, incluidas la recopilación, el almacenamiento, el uso, el intercambio y la eliminación.\n(c) \"LGPD\": Ley General de Protección de Datos de Brasil (Ley n.º 13.709/2018).\n(d) \"Responsable\" y \"Encargado\": las figuras definidas en la LGPD (Controlador y Operador), aplicables, cuando corresponda, a las relaciones entre Mooze, el Usuario y los Socios Regulados.';

  @override
  String get privacy_section_3_body =>
      '3.1. DATOS QUE MOOZE NO RECOPILA NI ALMACENA\nMooze NO realiza la recopilación en sus sistemas o servidores, en relación con los Usuarios de la Aplicación, de:\n(a) CPF, RG, pasaporte o cualquier documento de identificación civil;\n(b) nombre civil completo;\n(c) número de teléfono;\n(d) domicilio residencial o de correspondencia;\n(e) fecha de nacimiento;\n(f) datos biométricos (la identificación del dispositivo utilizada es un hash criptográfico unidireccional, y no constituye biometría personal);\n(g) claves privadas, frases semilla o contraseñas del Usuario;\n(h) imágenes, fotografías o videos: la cámara del dispositivo se utiliza exclusivamente para la lectura de códigos QR (direcciones y facturas de pago), con procesamiento realizado localmente en el propio dispositivo; ninguna imagen o captura se recopila, almacena ni transmite a Mooze ni a terceros.\n\n3.2. DATOS QUE MOOZE RECOPILA\nMooze recopila exclusivamente los siguientes datos:\n(a) APP ID: identificador técnico del dispositivo, generado a partir de funcionalidades del sistema operativo (MediaDRM en dispositivos Android, DeviceCheck en dispositivos iOS). El APP ID es un hash criptográfico unidireccional que, aisladamente, no permite la identificación personal del Usuario. Se utiliza exclusivamente para la prevención de fraudes y el control de límites operativos.\n(b) Datos de billetera: descriptors, direcciones y claves públicas derivados matemáticamente de las claves del Usuario, utilizados como parámetro técnico de enrutamiento automatizado para la entrega de activos digitales al Usuario durante la ejecución de los Servicios; ninguno de estos datos permite a Mooze mover ni acceder a fondos de los usuarios.\n(c) Blinding keys (claves de ocultamiento): claves criptográficas asociadas a Confidential Transactions en la Liquid Network, retenidas por Mooze exclusivamente para la verificación y conciliación de transacciones procesadas mediante la Aplicación en las funciones que involucran a Infratechs Asociadas vía PIX.\n(d) Datos de transacción: registros de las operaciones realizadas mediante la Aplicación, incluidos montos, tipos de activos, marcas temporales (timestamps), hashes de transacción y estado de ejecución. Estos datos se retienen a efectos de la prestación del Servicio, el soporte al Usuario, la conciliación con socios y el cumplimiento de eventuales obligaciones legales aplicables a Mooze en calidad de entidad no VASP.\n(e) Datos técnicos del dispositivo: información genérica de funcionamiento de la Aplicación, como la versión del sistema operativo, el modelo del dispositivo, la versión de la Aplicación instalada y los logs internos esenciales para la resolución de soporte y la depuración técnica. Estos datos no permiten la identificación personal del Usuario.\n(f) Token de notificación (push): identificador técnico generado por el servicio Firebase Cloud Messaging (Google LLC), utilizado exclusivamente para el envío de notificaciones operativas, como alertas de transacción, al dispositivo del Usuario. El token no contiene datos personales identificables, no se utiliza para publicidad, y su generación depende del permiso de notificaciones otorgado por el Usuario en el dispositivo.\n\n3.3. PERMISOS DEL DISPOSITIVO\nLa Aplicación solicita los siguientes permisos del dispositivo, siempre mediante autorización del Usuario en el sistema operativo y con las finalidades indicadas a continuación:\n(a) Cámara: exclusivamente para la lectura de códigos QR (direcciones y facturas de pago), con procesamiento local; las imágenes no se recopilan, almacenan ni transmiten;\n(b) Notificaciones: exclusivamente para el envío de alertas operativas de transacción, mediante el servicio Firebase Cloud Messaging (Google LLC);\n(c) Autenticación biométrica o credencial del dispositivo: exclusivamente para el bloqueo de acceso local a la Aplicación, procesada por el propio sistema operativo del dispositivo; Mooze no recopila, accede ni almacena datos biométricos;\n(d) Acceso a la red y a internet: para la comunicación con las redes Bitcoin, Liquid Network y Lightning Network y con los proveedores de infraestructura descritos en esta Política.';

  @override
  String get privacy_section_4_body =>
      '4.1. Cuando el Usuario realiza operaciones que involucran un pago vía PIX (Servicio A relativo a los términos de uso), los datos necesarios para el procesamiento del pago — incluidos el nombre civil del pagador, el CPF del pagador, la clave PIX, los datos bancarios y demás datos necesarios para el cumplimiento de las obligaciones de KYC, AML y Travel Rule — son recopilados y procesados exclusivamente por los Socios Regulados en Brasil vía servicios indirectos o directos con nuestros socios tecnológicos, dentro de los límites de sus respectivas actividades vía automatizaciones en sistemas vinculados al sistema financiero brasileño.\n\n4.2. Los Socios Regulados son:\n\n(a) PLEBIT.COM.BR Soluções em Tecnologia Ltda — CNPJ 43.375.652/0001-13;\n(b) Fits Instituição de Pagamento — CNPJ 13.203.354/0001-85;\n(c) Celcoin — CNPJ 13.935.893/0001-09;\n(d) PLEBZ INTERMEDIACAO DE PAGAMENTOS LTDA — CNPJ 45.808.899/0001-01.\n\nEsta lista de socios puede reducirse o ampliarse, de acuerdo con modificaciones o cambios contractuales y sus disponibilidades.\n\n4.3. La recopilación, el almacenamiento y el tratamiento de datos personales por parte de los Socios Regulados se rigen por las respectivas políticas de privacidad de dichas entidades, de conformidad con la LGPD y con la regulación del Banco Central de Brasil. Cada Socio Regulado actúa como Responsable autónomo de los datos personales que trata.\n\n4.4. La comunicación entre el software de Mooze y los Socios Regulados se limita a los datos estrictamente necesarios para el enrutamiento automatizado de la operación (monto, claves públicas, dirección de billetera de destino, identificador de la operación, identificadores criptográficos irreversibles derivados de datos del pagador y, cuando sea necesario, APP ID a efectos antifraude).\n\n4.5. Eulen.app LLC, en calidad de proveedora de infraestructura tecnológica y emisora del token DEPIX, y demás infratechs asociadas pueden recopilar y procesar datos operativos necesarios para la emisión de los tokens y actividades correlacionadas, conforme a sus propias políticas de privacidad, sin que Mooze actúe como Responsable de dichos datos.';

  @override
  String get privacy_section_5_body =>
      '5.1. Mooze comparte datos exclusivamente en las siguientes hipótesis:\n(a) Con los Socios Regulados y con Eulen.app LLC: datos estrictamente necesarios para el enrutamiento automatizado de las operaciones (direcciones de billetera, montos, identificadores de operación y APP ID cuando sea necesario a efectos antifraude).\n(b) Mediante determinación judicial: Mooze podrá proporcionar los datos bajo su posesión (APP ID, direcciones de billetera, blinding keys y datos correlacionados recopilados) mediante una orden judicial válida emanada de un tribunal competente, observadas las reglas de reconocimiento internacional de decisiones judiciales aplicables a entidades con sede en la República de las Islas Marshall.\n(c) Para el cumplimiento de una obligación legal: cuando lo exija la ley aplicable en la jurisdicción de la República de las Islas Marshall.\n(d) En procedimientos de MED conducidos por los Socios Regulados: suministro técnico del APP ID y de los datos correlacionados necesarios cuando se requieran, vía demandas legales, regulatorias o de compliance, informes probatorios de ejecución del servicio o exigencias por necesidad de defensa de dichos socios.\n\n5.2. Mooze NO vende, alquila, comercializa, cede ni comparte datos con terceros con fines de marketing, publicidad, analytics conductual ni ninguna finalidad no descrita en esta Política.\n\n5.3. Para viabilizar el envío de notificaciones push, el token de notificación del dispositivo es procesado por el servicio Firebase Cloud Messaging, proporcionado por Google LLC, exclusivamente con esa finalidad. Ningún otro dato personal se comparte con Google para el envío de notificaciones.';

  @override
  String get privacy_section_6_body =>
      '6.1. Cuando el Usuario contacta a Mooze mediante los canales de soporte (correo electrónico suporte@mooze.app o Telegram), los datos compartidos voluntariamente por el Usuario durante la comunicación (como el nombre de usuario en plataformas de mensajería, el contenido de los mensajes y eventuales capturas de pantalla) serán utilizados exclusivamente a efectos de atender la solicitud.\n\n6.2. Mooze no asocia, como regla, los datos de comunicación de soporte a APP IDs ni a direcciones de billetera, excepto cuando el propio Usuario proporcione dicha información voluntariamente a efectos de la resolución de un problema específico.';

  @override
  String get privacy_section_7_body =>
      '7.1. Mooze adopta medidas técnicas y organizativas razonables, compatibles con el estado de la técnica aplicable, para proteger los datos bajo su responsabilidad contra el acceso no autorizado, la destrucción, la pérdida, la alteración, la comunicación o la divulgación indebidas.\n\n7.2. Los datos recopilados por Mooze se almacenan en una infraestructura protegida, con controles de acceso y cifrado en tránsito y en reposo.\n\n7.3. Mooze no puede garantizar la seguridad absoluta en la transmisión de datos por internet ni en sistemas de almacenamiento electrónico. El Usuario reconoce que ningún método de transmisión o almacenamiento electrónico es íntegramente inmune a fallas.';

  @override
  String get privacy_section_8_body =>
      '8.1. Los datos recopilados por Mooze se retienen durante los siguientes períodos:\n(a) APP ID: 5 (cinco) años contados desde la última operación. Después de ese período, será eliminado, salvo obligación legal de retención.\n(b) Direcciones de billetera, descriptors, claves públicas y blinding keys: 5 (cinco) años contados desde la última operación, a efectos de verificación, conciliación y cumplimiento de eventuales obligaciones legales.\n(c) Datos de transacción: 5 (cinco) años contados desde la fecha de la transacción.\n(d) Datos técnicos del dispositivo: eliminados después de 5 (cinco) años de inactividad.\n\n8.2. Los plazos anteriores podrán extenderse cuando sea necesario para: (a) el cumplimiento de una obligación legal; (b) la atención de una orden judicial; (c) la defensa en un procedimiento judicial, administrativo o arbitral; (d) la mejora de sistemas antifraude propios o conjuntos con Socios Regulados e Infratechs Asociadas, en el volumen mínimamente necesario y de forma seudonimizada siempre que sea posible.';

  @override
  String get privacy_section_9_body =>
      '9.1. En observancia de la LGPD, y sin perjuicio de que Mooze no esté establecida en Brasil, Mooze reconoce al Usuario, en la medida aplicable al tratamiento efectivamente realizado, los siguientes derechos:\n(a) confirmación de la existencia de tratamiento de datos seudoanónimos;\n(b) evaluación de la solicitud de eliminación del APP ID asociado a su dispositivo y usuario del servicio de software Mooze\n\n9.2. El ejercicio de los derechos previstos en la cláusula 9.1 puede ser solicitado por el Usuario mediante los canales indicados en la Sección 12 de esta Política.\n\n9.3. Mooze responderá a las solicitudes en el plazo de 15 (quince) días hábiles, en los términos de la LGPD, admitiéndose una prórroga fundamentada en casos de complejidad técnica o volumen.\n\n9.4. La eliminación del APP ID, una vez atendida la solicitud, resultará en la desactivación del acceso del dispositivo a los Servicios que involucren referencial FIAT (Servicio A y Modo Comerciante de acuerdo con los términos de uso). En caso de reinstalación de la Aplicación, el acceso del aparato a los Servicios vía medios FIAT permanecerá bloqueado hasta una nueva solicitud formal, enviada desde el mismo correo electrónico utilizado en la solicitud de eliminación, con aceptación expresa e íntegra de estos Términos y de la Política de Privacidad.\n\n9.5. Determinados datos podrán ser retenidos o su eliminación podrá ser denegada incluso después de la solicitud de eliminación, cuando sea necesario para: (a) el cumplimiento de una obligación legal; (b) el ejercicio regular de derechos en un proceso judicial, administrativo o arbitral; (c) la prevención de fraudes (principalmente si el usuario con su APP ID tiene en curso involucramientos en impugnaciones de pagos ocurridas, por ejemplo, MED), en los términos del art. 7º, IX, y del art. 16 de la LGPD; conforme a los plazos indicados en la Sección 8.';

  @override
  String get privacy_section_10_body =>
      '10.1. Los datos recopilados por Mooze se almacenan y procesan en una infraestructura tecnológica ubicada fuera del territorio brasileño.\n\n10.2. La jurisdicción de datos aplicable a la actividad de tratamiento por parte de Mooze es la República de las Islas Marshall, donde Mooze está constituida y opera.\n\n10.3. Los datos operativos transmitidos a los Socios Regulados durante la ejecución del Servicio A conforme a los términos de uso se procesan y almacenan en Brasil, bajo la jurisdicción brasileña y de conformidad con la LGPD, bajo la responsabilidad exclusiva de los Socios Regulados en calidad de Responsables autónomos.\n\n10.4. La transferencia de datos de Brasil a la infraestructura de Mooze (cuando la haya), en la medida en que constituya una transferencia internacional a efectos de la LGPD, se realiza con base en las hipótesis legales aplicables (art. 33 de la LGPD), incluidas, según el caso, la necesidad de ejecución de un contrato del cual el Usuario es parte y el cumplimiento de una obligación legal.';

  @override
  String get privacy_section_11_body =>
      '11.1. Mooze se reserva el derecho de modificar esta Política en cualquier momento, publicando la versión actualizada en la Aplicación y en https://mooze.app/, con indicación de la fecha de la nueva versión.\n\n11.2. Las modificaciones relevantes serán comunicadas al Usuario mediante la Aplicación o el canal de soporte en Telegram.\n\n11.3. La continuidad de la utilización de la Aplicación después de la publicación de modificaciones constituye la aceptación tácita de la Política actualizada.';

  @override
  String get privacy_section_12_body =>
      '12.1. Para dudas o solicitudes relacionadas con esta Política de Privacidad, el Usuario podrá contactar a Mooze por los siguientes canales oficiales:\n(a) Correo electrónico: suporte@mooze.app\n(b) Canal de soporte en Telegram: https://t.me/+zkNS6KIDsEcyZDkx (también accesible vía https://moozeapp.keepo.bio)\n(c) FAQ automatizado vía Telegram\n\n12.2. Las notificaciones formales relacionadas con datos personales deben dirigirse a Mooze Labs LLC, Trust Company Complex, Ajeltake Island, Ajeltake Road, Majuro, Marshall Islands MH96960, República de las Islas Marshall, con copia al correo electrónico suporte@mooze.app; dichos datos de envío podrán obtenerse mediante contacto a este mismo correo electrónico.\n\n12.3. Mooze realizará esfuerzos para responder a las comunicaciones en el plazo de 15 (quince) días hábiles.';

  @override
  String get developer_title => 'Hub de la Billetera';

  @override
  String get developer_copy_debug_tooltip => 'Copiar información de depuración';

  @override
  String get developer_debug_copied => '¡Información de depuración copiada!';

  @override
  String get developer_sync_light_success =>
      '¡Sincronización rápida completada!';

  @override
  String get developer_sync_full_success =>
      '¡Sincronización completa concluida!';

  @override
  String get developer_rescan_success =>
      '¡Swaps onchain reescaneados con éxito!';

  @override
  String get developer_refundables_title => 'Reembolsos pendientes';

  @override
  String developer_refundables_message(int count) {
    return 'Se encontraron $count transacción(es) pendiente(s) que pueden reembolsarse.\n\n¿Desea verlas ahora?';
  }

  @override
  String get developer_later => 'Más tarde';

  @override
  String get developer_view_now => 'Ver ahora';

  @override
  String get developer_email_ready => '¡Email listo para enviar!';

  @override
  String get developer_share_logs_success => '¡Logs compartidos con éxito!';

  @override
  String developer_sync_light_error(String error) {
    return 'Error en sincronización rápida: $error';
  }

  @override
  String developer_sync_full_error(String error) {
    return 'Error en sincronización completa: $error';
  }

  @override
  String developer_rescan_error(String error) {
    return 'Error al reescanear swaps: $error';
  }

  @override
  String developer_export_error(String error) {
    return 'Error al exportar logs: $error';
  }

  @override
  String developer_share_logs_error(String error) {
    return 'Error al compartir logs: $error';
  }

  @override
  String developer_log_retention_days(int days) {
    return '$days días';
  }

  @override
  String get developer_clear_memory_success =>
      '¡Logs de memoria limpiados con éxito!';

  @override
  String get developer_clear_db_success =>
      '¡Logs de la base de datos limpiados con éxito!';

  @override
  String get developer_clear_all_success =>
      '¡Todos los logs limpiados con éxito!';

  @override
  String developer_clear_error(String error) {
    return 'Error al limpiar logs: $error';
  }

  @override
  String get developer_system_info => 'Información del sistema';

  @override
  String get developer_app_version => 'Versión de la app';

  @override
  String get developer_sdk_version => 'Versión del SDK';

  @override
  String get developer_balance => 'Saldo';

  @override
  String get developer_pending_balance => 'Saldo pendiente';

  @override
  String get developer_logs_memory => 'Logs (Memoria)';

  @override
  String get developer_logs_db => 'Logs (Base de datos)';

  @override
  String get developer_log_retention_label => 'Retención de logs';

  @override
  String get developer_tools_title => 'Herramientas';

  @override
  String get developer_tools_subtitle => 'Sincronización, logs y diagnósticos';

  @override
  String get developer_action_light_sync => 'Light Sync';

  @override
  String get developer_action_light_sync_tooltip =>
      'Sincronización rápida (transacciones, saldos, precios)';

  @override
  String get developer_action_full_sync => 'Full Sync';

  @override
  String get developer_action_full_sync_tooltip =>
      'Sincronización completa de la blockchain';

  @override
  String get developer_action_rescan => 'Rescan';

  @override
  String get developer_action_rescan_tooltip => 'Reescanear swaps onchain';

  @override
  String get developer_action_refund => 'Reembolso';

  @override
  String get developer_action_refund_tooltip => 'Ir a pantalla de reembolso';

  @override
  String get developer_action_view_logs => 'Ver Logs';

  @override
  String get developer_action_view_logs_tooltip => 'Ver logs de la aplicación';

  @override
  String get developer_action_export => 'Exportar';

  @override
  String get developer_action_export_tooltip => 'Exportar logs como ZIP';

  @override
  String get developer_action_clear_logs => 'Limpiar Logs';

  @override
  String get developer_action_clear_logs_tooltip => 'Limpiar todos los logs';

  @override
  String get developer_action_force_crash => 'Forzar un fallo';

  @override
  String get developer_action_force_crash_subtitle =>
      'Solo en debug · va a la exportación';

  @override
  String get developer_action_force_crash_tooltip =>
      'Lanza un error que nadie atrapa';

  @override
  String get developer_bitcoin_tip => 'Bloque Bitcoin actual';

  @override
  String get developer_unavailable => 'no disponible';

  @override
  String get developer_liquid_balances => 'Saldos Liquid';

  @override
  String get developer_section_synchronisation => 'Sincronización';

  @override
  String get developer_section_diagnostics => 'Diagnósticos';

  @override
  String get developer_section_cross_chain_demo => 'Demostración entre redes';

  @override
  String get developer_action_cross_chain_demo_send => 'Enviar a otra red';

  @override
  String get developer_action_cross_chain_demo_send_subtitle =>
      'Hasta el envío, sin gastar saldo';

  @override
  String get developer_action_cross_chain_demo_stop =>
      'Salir de la demostración';

  @override
  String get developer_action_cross_chain_demo_stop_subtitle =>
      'Vuelve al backend y a la billetera';

  @override
  String get developer_action_cross_chain_demo_tooltip =>
      'Datos falsos de la vista previa: nada sale del teléfono y la billetera no cambia';

  @override
  String get developer_section_cross_chain => 'Entre redes';

  @override
  String get developer_action_cross_chain_sends => 'Crear envíos de ejemplo';

  @override
  String get developer_action_cross_chain_sends_subtitle =>
      'USDT y USDC en 7 redes, en etapas distintas';

  @override
  String get developer_action_cross_chain_clear => 'Quitar ejemplos';

  @override
  String developer_action_cross_chain_clear_subtitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count en el historial',
      one: '1 en el historial',
      zero: 'Ninguno en el historial',
    );
    return '$_temp0';
  }

  @override
  String get developer_action_cross_chain_tooltip =>
      'Solo en esta sesión: no se envía nada y la billetera no cambia';

  @override
  String get developer_cross_chain_samples_added =>
      'Ejemplos añadidos al historial';

  @override
  String get developer_cross_chain_open_history => 'Ver';

  @override
  String get developer_cross_chain_samples_cleared => 'Ejemplos quitados';

  @override
  String get developer_time_just_now => 'ahora mismo';

  @override
  String developer_time_seconds_ago(int seconds) {
    return 'hace ${seconds}s';
  }

  @override
  String developer_time_minutes_ago(int minutes) {
    return 'hace ${minutes}min';
  }

  @override
  String developer_time_hours_ago(int hours) {
    return 'hace ${hours}h';
  }

  @override
  String developer_time_days_ago(int days) {
    return 'hace ${days}d';
  }

  @override
  String get export_logs_title => 'Exportar Logs';

  @override
  String get export_logs_description =>
      'Los logs de la aplicación ayudan a nuestro equipo a resolver problemas. ¿Cómo desea compartirlos?';

  @override
  String get export_logs_by_email => 'Enviar por correo electrónico';

  @override
  String get export_logs_share => 'Guardar/Compartir';

  @override
  String get export_logs_include_amounts => 'Incluir montos';

  @override
  String get export_logs_include_amounts_hint =>
      'Si está desactivado, el archivo omite saldos y montos. Las direcciones siempre salen acortadas.';

  @override
  String get clear_logs_title => 'Limpiar Logs';

  @override
  String get clear_logs_description => 'Elija qué desea limpiar:';

  @override
  String get clear_logs_option_memory => 'Memoria';

  @override
  String clear_logs_option_memory_desc(int count) {
    return 'Limpiar solo logs en memoria ($count logs)';
  }

  @override
  String get clear_logs_option_db => 'Base de datos';

  @override
  String clear_logs_option_db_desc(int count) {
    return 'Limpiar solo logs de la base de datos ($count logs)';
  }

  @override
  String get clear_logs_option_all => 'Todos';

  @override
  String get clear_logs_option_all_desc =>
      'Limpiar memoria, archivos y base de datos';

  @override
  String get clear_logs_cancel => 'Cancelar';

  @override
  String get logs_viewer_title => 'Logs de la aplicación';

  @override
  String get logs_viewer_loading => 'Cargando logs...';

  @override
  String get logs_viewer_empty => 'No se encontraron logs';

  @override
  String get logs_source_memory => 'Memoria';

  @override
  String get logs_source_database => 'Base de datos';

  @override
  String get logs_source_all => 'Todos';

  @override
  String get logs_filter_search_hint => 'Buscar logs...';

  @override
  String get logs_filter_all => 'Todos';

  @override
  String get logs_detail_level => 'Nivel';

  @override
  String get logs_detail_timestamp => 'Fecha/hora';

  @override
  String get logs_detail_message => 'Mensaje:';

  @override
  String get logs_detail_error_label => 'Error:';

  @override
  String get logs_detail_stack_trace => 'Stack Trace:';

  @override
  String get logs_detail_copy => 'Copiar log';

  @override
  String get logs_detail_copied => '¡Log copiado!';

  @override
  String get logs_overview_title => 'Actividad de logs';

  @override
  String get logs_overview_subtitle => 'Diagnóstico de la app en tiempo real';

  @override
  String get logs_source_label => 'Origen';

  @override
  String get logs_levels_label => 'Niveles';

  @override
  String get logs_entries_label => 'entradas';

  @override
  String get logs_detail_tag => 'Tag';

  @override
  String get receive_title => 'Recibir Activos';

  @override
  String get receive_info_title => 'Cómo recibir activos';

  @override
  String get receive_info_step1_title => 'Selecciona el activo';

  @override
  String get receive_info_step1_desc =>
      'Elige qué criptomoneda quieres recibir';

  @override
  String get receive_info_step2_title => 'Elige la red';

  @override
  String get receive_info_step2_desc => 'Bitcoin (on-chain) o Liquid';

  @override
  String get receive_info_step3_title => 'Genera el código QR';

  @override
  String get receive_info_step3_desc =>
      'Comparte con quien te va a enviar el pago';

  @override
  String get receive_info_close_hint => 'Toca fuera de esta área para cerrar';

  @override
  String get receive_qr_title => 'Recibir Pago';

  @override
  String get receive_qr_amount_label => 'Monto:';

  @override
  String get receive_qr_description_label => 'Descripción:';

  @override
  String get receive_qr_address_title => 'Dirección de Recepción';

  @override
  String get receive_qr_copy_address => 'Copiar Dirección';

  @override
  String get receive_qr_copied => '¡Copiado!';

  @override
  String get receive_qr_request_copied => 'Dirección completa copiada';

  @override
  String get receive_qr_error =>
      'No se pudo generar el código QR. Inténtalo de nuevo.';

  @override
  String get receive_connection_error =>
      'Hubo un problema de conexión. Por favor, inténtalo de nuevo.';

  @override
  String get receive_amount_error_prices_unavailable =>
      'Cotización no disponible ahora. Inténtalo de nuevo más tarde.';

  @override
  String get receive_amount_error_invalid =>
      'No se pudo validar el monto. Inténtalo de nuevo.';

  @override
  String get receive_network_bitcoin_onchain => 'Bitcoin On-chain';

  @override
  String get receive_network_liquid_network => 'Liquid Network';

  @override
  String get receive_network_unknown => 'Desconocida';

  @override
  String get receive_select_asset => 'Selecciona un activo';

  @override
  String get receive_select_network => 'Selecciona la red';

  @override
  String get receive_asset_hint_btc =>
      'Bitcoin on-chain es la única red disponible para BTC';

  @override
  String get receive_asset_hint_lbtc => 'L-BTC es Bitcoin en la red Liquid';

  @override
  String receive_asset_hint_liquid_only(String name) {
    return '$name solo soporta la red Liquid';
  }

  @override
  String get receive_select_asset_first => 'Selecciona un activo primero';

  @override
  String get receive_network_label_bitcoin => 'Bitcoin';

  @override
  String get receive_network_label_liquid => 'Liquid';

  @override
  String get receive_network_subtitle_onchain => 'On-chain';

  @override
  String get receive_network_subtitle_instant => 'Instantáneo';

  @override
  String get receive_network_subtitle_private => 'Privado';

  @override
  String get receive_amount_label => 'Monto';

  @override
  String get receive_amount_hint_required => 'Ingresa el monto (obligatorio)';

  @override
  String get receive_amount_hint_optional => 'Ingresa el monto (opcional)';

  @override
  String get receive_amount_helper_disabled =>
      'Selecciona un activo y red primero';

  @override
  String get receive_amount_helper_optional =>
      'Monto opcional para Bitcoin/Liquid';

  @override
  String get receive_amount_sats_label => 'Monto en Satoshis:';

  @override
  String get receive_bitcoin_valid => 'Monto válido para Bitcoin';

  @override
  String get receive_liquid_valid => 'Monto válido para Liquid';

  @override
  String get receive_description_label => 'Descripción (opcional)';

  @override
  String get receive_description_hint => 'Ej: Pago del almuerzo';

  @override
  String get receive_description_add => 'Añadir descripción';

  @override
  String get receive_generate_qr => 'Generar factura';

  @override
  String get receive_select_asset_network => 'Selecciona un activo y red';

  @override
  String get receive_conversion_loading => 'Cargando conversiones...';

  @override
  String get receive_conversion_equivalent => 'Conversiones equivalentes:';

  @override
  String get receive_satoshis_label => 'Satoshis:';

  @override
  String get wallet_title => 'Mi Billetera';

  @override
  String get wallet_assets_tab => 'Activos';

  @override
  String get wallet_balance_available => 'Saldo disponible:';

  @override
  String get wallet_send => 'Enviar';

  @override
  String get wallet_receive => 'Recibir';

  @override
  String get wallet_send_title => 'Revisar Transacción';

  @override
  String get wallet_send_all_title => 'Revisar Envío Total';

  @override
  String get wallet_send_calculating_total => 'Calculando envío total...';

  @override
  String get wallet_send_preparing => 'Preparando transacción...';

  @override
  String get wallet_send_prepare_error => 'Error al preparar la transacción';

  @override
  String get wallet_send_dust_warning =>
      'Hay problemas con esta transacción. Verifica los datos.';

  @override
  String wallet_send_price_stale(String unit) {
    return 'Cotización no disponible o desactualizada. Ingresa el monto en $unit.';
  }

  @override
  String wallet_send_quote_line(String ticker, String price, String time) {
    return '1 $ticker = $price · actualizado a las $time';
  }

  @override
  String get ops_unknown_title => 'Envío sin confirmación';

  @override
  String get ops_unknown_body =>
      'No pudimos confirmar si un pago se envió. No lo envíes de nuevo: estamos verificando la red.';

  @override
  String get ops_check_status => 'Verificar estado';

  @override
  String get ops_pix_unknown_title => 'Pix sin confirmación';

  @override
  String get ops_pix_unknown_body =>
      'No pudimos confirmar si el DePix de un Pix salió de la billetera. No pagues de nuevo: estamos verificando la red.';

  @override
  String get ops_cross_chain_unknown_title =>
      'Depósito en SideShift sin confirmación';

  @override
  String get ops_cross_chain_unknown_body =>
      'No pudimos confirmar si el depósito de una transferencia o un intercambio por SideShift salió de la billetera. No lo envíes de nuevo: estamos verificando la red.';

  @override
  String get ops_unreadable_title => 'No pudimos leer una operación';

  @override
  String get ops_unreadable_body =>
      'Encontramos el registro de una operación que no pudimos leer. Si parece que falta algún pago, habla con soporte.';

  @override
  String get send_unknown_rebroadcast => 'Reenviar la misma transacción';

  @override
  String get send_unknown_home => 'Volver al inicio';

  @override
  String get send_not_sent_title => 'Pago no enviado';

  @override
  String get send_not_sent_body =>
      'Confirmamos que este pago no salió de la billetera. Puedes enviarlo ahora.';

  @override
  String get send_not_sent_retry => 'Enviar ahora';

  @override
  String get send_replaced_title => 'Pago reemplazado';

  @override
  String get send_replaced_body =>
      'Las monedas de este pago fueron gastadas por otra transacción. Revisa el historial antes de enviar de nuevo.';

  @override
  String get swap_slow_notice =>
      'Está tardando más de lo esperado. No inicies otro intercambio: te avisaremos aquí.';

  @override
  String get swap_unknown_title => 'Intercambio sin confirmación';

  @override
  String get swap_unknown_body =>
      'No pudimos confirmar si el intercambio se completó. No hagas otro intercambio: estamos verificando la red.';

  @override
  String get swap_not_sent_title => 'Intercambio no realizado';

  @override
  String get swap_not_sent_body =>
      'Confirmamos que este intercambio no salió de la billetera. Puedes hacer uno nuevo.';

  @override
  String get swap_not_sent_retry => 'Hacer un nuevo intercambio';

  @override
  String get swap_replaced_title => 'Intercambio reemplazado';

  @override
  String get swap_replaced_body =>
      'Las monedas de este intercambio fueron gastadas por otra transacción. Revisa el historial antes de intercambiar de nuevo.';

  @override
  String get swap_close => 'Cerrar';

  @override
  String get peg_unknown_title => 'Conversión sin confirmación';

  @override
  String get peg_unknown_body =>
      'No pudimos confirmar si el depósito de la conversión salió. No hagas otra conversión: estamos verificando la red.';

  @override
  String get peg_address_mismatch_body =>
      'SideSwap informó una dirección diferente para esta conversión. No se envió nada. Inténtalo de nuevo más tarde.';

  @override
  String get peg_error_generic =>
      'No se pudo hacer la conversión ahora. Inténtalo de nuevo.';

  @override
  String get peg_error_provider_rejected =>
      'SideSwap rechazó esta conversión. Inténtalo de nuevo más tarde.';

  @override
  String get peg_error_wallet_busy =>
      'Otra operación de la billetera está en curso. Inténtalo de nuevo en unos instantes.';

  @override
  String get wallet_send_all_info =>
      'Enviando todos los fondos disponibles. Las tarifas se descontarán automáticamente del total.';

  @override
  String get wallet_send_destination_network => 'Red de Destino';

  @override
  String get wallet_send_destination_address => 'Dirección de Destino';

  @override
  String get wallet_send_fee_details => 'Detalle de Tarifas';

  @override
  String get wallet_send_network_fee => 'Tarifa de Red';

  @override
  String get wallet_send_service_fee => 'Tarifa de Servicio';

  @override
  String get wallet_send_total_fees => 'Tarifas Totales';

  @override
  String get wallet_send_free => 'Gratis';

  @override
  String get wallet_send_loading_price => 'Cargando precio...';

  @override
  String get wallet_send_calc_value_error => 'Error al calcular el monto';

  @override
  String get wallet_send_calculating_value => 'Calculando monto...';

  @override
  String get wallet_send_tx_error_title => 'Error en la Transacción';

  @override
  String get wallet_send_tx_error_desc => 'No se pudo enviar la transacción:';

  @override
  String get wallet_send_tx_error_check =>
      'Verifica los datos e inténtalo de nuevo.';

  @override
  String wallet_send_wallet_error(String description) {
    return 'Error al acceder a la billetera: $description';
  }

  @override
  String get wallet_send_send_all_label => 'Enviar Todo';

  @override
  String wallet_send_asset_label(String asset) {
    return 'Enviar $asset';
  }

  @override
  String get wallet_onchain_network => 'Bitcoin On-chain';

  @override
  String get wallet_amount => 'Monto';

  @override
  String get wallet_network_fee => 'Tarifa de red';

  @override
  String get wallet_total => 'Total';

  @override
  String get wallet_destination => 'Destino';

  @override
  String get wallet_fee_calculated_note =>
      'La tarifa se calculó según la velocidad seleccionada.';

  @override
  String get wallet_slide_to_confirm => 'Desliza para confirmar';

  @override
  String get wallet_speed_economic => 'Económica';

  @override
  String get wallet_speed_economic_desc =>
      'Confirmación más lenta, tarifa menor';

  @override
  String get wallet_speed_normal => 'Normal';

  @override
  String get wallet_speed_normal_desc => 'Equilibrio entre velocidad y costo';

  @override
  String get wallet_speed_priority => 'Prioritaria';

  @override
  String get wallet_speed_priority_desc =>
      'Confirmación más rápida, tarifa mayor';

  @override
  String wallet_speed_label(String speed) {
    return 'Velocidad: $speed';
  }

  @override
  String get wallet_tx_not_found => 'Transacción no encontrada';

  @override
  String get wallet_tx_not_found_error => 'Error: transacción no encontrada';

  @override
  String wallet_send_tx_error(String error) {
    return 'Error al enviar la transacción: $error';
  }

  @override
  String get wallet_fee_speed_title => 'Velocidad de la transacción';

  @override
  String get wallet_fee_economic => 'Económica';

  @override
  String get wallet_fee_economic_eta => '~60+ min';

  @override
  String get wallet_fee_normal => 'Normal';

  @override
  String get wallet_fee_normal_eta => '~30 min';

  @override
  String get wallet_fee_fast => 'Rápida';

  @override
  String get wallet_fee_fast_eta => '~10 min';

  @override
  String get wallet_fee_custom => 'Personalizada';

  @override
  String get wallet_fee_custom_choose => 'Definir tarifa';

  @override
  String get wallet_fee_custom_rate_label => 'Tarifa en sat/vB';

  @override
  String get wallet_fee_custom_decrease => 'Bajar la tarifa';

  @override
  String get wallet_fee_custom_increase => 'Subir la tarifa';

  @override
  String wallet_fee_custom_eta(String eta) {
    return 'Confirmación estimada: $eta';
  }

  @override
  String get wallet_fee_custom_below_relay =>
      'Por debajo de 1 sat/vB, no todos los nodos retransmiten la transacción. El envío puede ser rechazado o tardar mucho en confirmarse.';

  @override
  String wallet_fee_custom_below_low(int rate) {
    return 'Por debajo de Económica ($rate sat/vB). La confirmación puede tardar horas o días.';
  }

  @override
  String wallet_fee_custom_above_fast(int rate) {
    return 'Muy por encima de Rápida ($rate sat/vB). Puedes pagar más de lo necesario.';
  }

  @override
  String get wallet_fee_unavailable_title =>
      'No se pudo estimar la tarifa de la red ahora';

  @override
  String get wallet_fee_unavailable_body_manual =>
      'El envío queda bloqueado hasta que cargue la tarifa o hasta que definas una tarifa a mano.';

  @override
  String get wallet_fee_manual_warning =>
      'La app no pudo consultar las tarifas actuales de la red. Revísalas antes de definir la tuya: una tarifa baja puede dejar la transacción atascada durante horas o días, y una alta paga más de lo necesario.';

  @override
  String wallet_fee_manual_below_min(String rate) {
    return 'La tarifa debe ser de al menos $rate sat/vB.';
  }

  @override
  String get wallet_send_review_fee_unavailable =>
      'No se pudo estimar la tarifa de la red ahora. Inténtalo de nuevo en unos instantes.';

  @override
  String get tx_confirmed_title => '¡Transacción Confirmada!';

  @override
  String tx_received_asset(String ticker) {
    return 'Recibiste $ticker';
  }

  @override
  String get tx_received => 'Recibido';

  @override
  String get tx_id => 'ID de Transacción';

  @override
  String get tx_back_to_dashboard => 'Volver al panel';

  @override
  String get tx_history_title => 'Historial de transacciones';

  @override
  String get tx_history_pix_title => 'Historial de PIX';

  @override
  String get tx_detail_title => 'Detalles de la Transacción';

  @override
  String get tx_detail_swap_unfinished => 'Swap no completado';

  @override
  String get tx_detail_swap_refunded => 'Swap reembolsado';

  @override
  String get tx_detail_swap_completed => 'Intercambio completado';

  @override
  String get tx_detail_swap_in_progress => 'Intercambio en curso';

  @override
  String get tx_detail_refund_available_msg =>
      'Esta transacción no se completó con éxito. Tus fondos están seguros y disponibles para reembolso. Usa el botón de abajo para solicitarlo.';

  @override
  String get tx_detail_refund_processed_msg =>
      'El reembolso de esta transacción ya fue procesado o se está enviando. Tus fondos serán devueltos en breve.';

  @override
  String get tx_filter_title => 'Filtros';

  @override
  String get tx_filter_sort_by => 'Ordenar por';

  @override
  String get tx_filter_type => 'Tipo de transacción';

  @override
  String get tx_filter_status => 'Estado';

  @override
  String get tx_filter_currency => 'Moneda';

  @override
  String get tx_filter_period => 'Período';

  @override
  String get tx_filter_period_custom => 'Período personalizado';

  @override
  String get tx_filter_clear_period => 'Borrar período';

  @override
  String get tx_filter_clear_filters => 'Borrar filtros';

  @override
  String get tx_filter_apply => 'Aplicar filtros';

  @override
  String get tx_type_all => 'Todas';

  @override
  String get tx_type_send => 'Envío';

  @override
  String get tx_type_receive => 'Recepción';

  @override
  String get tx_type_swap => 'Swap';

  @override
  String get tx_status_all => 'Todos';

  @override
  String get tx_status_pending => 'Pendiente';

  @override
  String get tx_status_confirmed => 'Confirmado';

  @override
  String get tx_status_failed => 'Falló';

  @override
  String get tx_status_refundable => 'Reembolsable';

  @override
  String get wallet_errors_insufficient_funds =>
      'Fondos insuficientes en la billetera.';

  @override
  String get wallet_errors_invalid_address => 'Dirección inválida.';

  @override
  String get wallet_errors_connection_failed => 'Falló la conexión.';

  @override
  String get wallet_errors_tx_cannot_finalize =>
      'La transacción no puede finalizarse.';

  @override
  String get wallet_errors_invalid_asset => 'Activo inválido.';

  @override
  String get wallet_errors_invalid_amount => 'Monto inválido.';

  @override
  String get wallet_errors_connection => 'Error de conexión';

  @override
  String get wallet_errors_submission_unknown =>
      'No pudimos confirmar si la transacción se envió. No la envíes de nuevo.';

  @override
  String get wallet_errors_fee_changed =>
      'La tarifa cambió desde la revisión. Revisa el envío de nuevo.';

  @override
  String get wallet_errors_amount_changed =>
      'El monto cambió desde la revisión. Revisa el envío de nuevo.';

  @override
  String get wallet_errors_draft_stale =>
      'La revisión de este envío ya no es válida. Revisa el envío de nuevo.';

  @override
  String get wallet_errors_insufficient_fee_asset =>
      'Saldo de L-BTC insuficiente para la tarifa de la red.';

  @override
  String get wallet_errors_internal => 'Error interno';

  @override
  String get swap_title => 'Swap';

  @override
  String get swap_you_send => 'Tú envías';

  @override
  String get swap_you_receive => 'Tú recibes';

  @override
  String swap_rate_line(String from, String rate, String to) {
    return '1 $from = $rate $to';
  }

  @override
  String get swap_insufficient_balance =>
      'Saldo insuficiente para realizar el swap';

  @override
  String get swap_updating_quote => 'Actualizando cotización...';

  @override
  String swap_amount_bounds(Object max, Object min) {
    return 'Mín: $min sats · Máx: $max sats (saldo)';
  }

  @override
  String swap_min_value_sats(String sats) {
    return 'Valor mínimo: $sats sats';
  }

  @override
  String get swap_peg_unavailable_test_network =>
      'Las conversiones entre Bitcoin y Liquid no están disponibles en la red de prueba: SideSwap no las ofrece allí.';

  @override
  String get swap_sideshift_unavailable_test_network =>
      'Los intercambios entre Bitcoin y USDT o DePix no están disponibles en la red de prueba: SideShift no los ofrece allí.';

  @override
  String swap_sideshift_min_amount(String amount) {
    return 'Valor mínimo: $amount';
  }

  @override
  String swap_sideshift_max_amount(String amount) {
    return 'Valor máximo: $amount';
  }

  @override
  String get swap_sideshift_network_fee => 'Tarifa de red';

  @override
  String swap_sideshift_network_fee_line(String fee) {
    return 'Tarifa de red: $fee';
  }

  @override
  String swap_sideshift_fee_in_asset_note(String asset) {
    return 'Sin L-BTC en la billetera, la tarifa de red se paga en $asset a través de SideSwap.';
  }

  @override
  String swap_sideshift_quote_valid_for(String time) {
    return 'Cotización válida por $time';
  }

  @override
  String get swap_sideshift_refund_note =>
      'Recibes exactamente el monto revisado. Si el intercambio no se realiza, SideShift devuelve el depósito a esta billetera.';

  @override
  String get swap_sideshift_unknown_body =>
      'No pudimos confirmar si el depósito del intercambio salió de la billetera. No hagas otro intercambio: el historial sigue el resultado.';

  @override
  String get swap_sideshift_error_fee_limit =>
      'La tarifa de red subió por encima del máximo aceptado. No se envió nada.';

  @override
  String get swap_sideshift_error_not_connected =>
      'La billetera aún no está conectada. Espera la sincronización e inténtalo de nuevo.';

  @override
  String swap_min_amount_sats(String sats) {
    return 'Cantidad mínima: $sats sats';
  }

  @override
  String get swap_no_liquidity_title => 'Sin Liquidez';

  @override
  String get swap_no_liquidity_body =>
      'En este momento no hay liquidez disponible en Sideswap para realizar esta operación.';

  @override
  String get swap_use_asset_value => 'Usar monto en activo';

  @override
  String swap_use_currency_value(String currency) {
    return 'Usar monto en $currency';
  }

  @override
  String swap_expires_in(int seconds) {
    return 'Expira en ${seconds}s';
  }

  @override
  String get swap_quote_refreshing => 'Actualizando cotización...';

  @override
  String get swap_quote_outdated_title => 'Cotización desactualizada';

  @override
  String get swap_quote_outdated_body =>
      'Toca actualizar para obtener la cotización más reciente.';

  @override
  String get swap_refresh_action => 'Actualizar';

  @override
  String get swap_rate_label => 'Tasa';

  @override
  String get swap_confirm_title => 'Confirmar Swap';

  @override
  String get swap_confirm_estimate => 'Estimación';

  @override
  String get swap_confirm_sending => 'Enviando:';

  @override
  String get swap_confirm_boltz_fee => 'Tarifa de servicio Boltz:';

  @override
  String get swap_confirm_tx_fee => 'Tarifa de transacción:';

  @override
  String get swap_confirm_total_fees => 'Tarifas totales:';

  @override
  String get swap_confirm_receiving => 'Recibiendo:';

  @override
  String get swap_confirm_server_fee => 'Tarifa del servidor';

  @override
  String get swap_confirm_fixed_fee => 'Tarifa fija';

  @override
  String get swap_confirm_total_fees_short => 'Tarifas totales';

  @override
  String swap_confirm_error(String error) {
    return 'Error al confirmar: $error';
  }

  @override
  String get pix_confirm_title => 'Confirmar transacción';

  @override
  String get pix_generating_qr => 'Generando código QR...';

  @override
  String get pix_deposit_timeout =>
      'La operación tardó demasiado en responder. Inténtalo de nuevo.';

  @override
  String get pix_deposit_unknown_title => 'La respuesta tardó demasiado';

  @override
  String get pix_deposit_unknown_body =>
      'Es posible que el cobro se haya creado sin que su código llegara a la app. Sin el código, nadie puede pagarlo. Espera unos minutos antes de intentarlo de nuevo.';

  @override
  String get pix_deposit_create_failed =>
      'No se pudo generar el cobro Pix. Inténtalo de nuevo.';

  @override
  String get pix_deposit_not_found => 'Depósito no encontrado.';

  @override
  String get pix_deposit_failed_body =>
      'No se pudo completar este depósito. Si necesitas ayuda, contacta con soporte e indica el ID del depósito.';

  @override
  String get pix_processing_unavailable =>
      'No es posible procesar transacciones PIX en este momento. Inténtalo más tarde.';

  @override
  String get pix_select_asset => 'Selecciona un activo';

  @override
  String get pix_floating_rate_title => 'Tipo de Cambio Flotante';

  @override
  String get pix_floating_rate_body =>
      'Importante: el L-BTC tiene variación de precio.\nPor eso, el monto en BRL que recibes puede diferir del esperado.\nLa conversión a BRL usa el tipo de cambio al momento de la finalización.';

  @override
  String get pix_dont_show_again => 'No volver a mostrar';

  @override
  String get pix_disclaimer_header => 'Para una mejor experiencia con PIX:';

  @override
  String get pix_disclaimer_max_consecutive =>
      'Máx. 3 PIX consecutivos del mismo titular en 30 min.';

  @override
  String get pix_disclaimer_daily_limit =>
      'Límite R\$ 5.000/día por titular (nivel bancario).';

  @override
  String get pix_disclaimer_outside_rules =>
      'Las transferencias fuera de las reglas se devuelven al pagador.';

  @override
  String get pix_disclaimer_analyzed =>
      'El 100% de los PIX son analizados por infraestructura conjunta — reembolso automático si se sospecha automatización.';

  @override
  String get pix_disclaimer_avg_time =>
      'Tiempo medio: 5 a 25 min. PIX con señales de riesgo bancario: 3–7 días hábiles (reembolsable).';

  @override
  String get pix_deposit_title => 'Detalles del Depósito PIX';

  @override
  String get pix_deposit_label => 'Depósito PIX';

  @override
  String get pix_deposit_date => 'Fecha';

  @override
  String get pix_deposit_target_asset => 'Activo de destino';

  @override
  String get pix_deposit_value => 'Monto';

  @override
  String get pix_deposit_pix_key => 'Clave PIX';

  @override
  String get pix_deposit_id => 'ID del Depósito';

  @override
  String get pix_deposit_received_value => 'Monto recibido';

  @override
  String get pix_deposit_tx_id => 'TX ID';

  @override
  String get pix_deposit_expired => 'Plazo vencido';

  @override
  String get pix_deposit_time_remaining => 'Tiempo restante para pagar';

  @override
  String get pix_deposit_invalid => 'Este PIX ya no es válido';

  @override
  String get pix_deposit_share_action => 'Compartir código Pix';

  @override
  String get pix_deposit_share_action_subtitle => 'Envíalo a quien va a pagar';

  @override
  String get pix_deposit_qr_action => 'Mostrar código QR';

  @override
  String get pix_deposit_qr_action_subtitle => 'Para pagar en persona';

  @override
  String get pix_deposit_qr_caption =>
      'Muestra el código QR o comparte el código Pix';

  @override
  String get pix_deposit_info => 'Información';

  @override
  String get pix_deposit_view_explorer => 'Ver en el Explorer';

  @override
  String get pix_deposit_view_chain => 'Ver en la blockchain';

  @override
  String get human_verif_title => 'Verificación de Humanidad';

  @override
  String get human_verif_intro_title => 'Verifica que eres humano';

  @override
  String get human_verif_intro_body =>
      'Para garantizar la seguridad de la plataforma, debemos verificar que eres una persona real.';

  @override
  String get human_verif_step1_title => 'Pago simbólico';

  @override
  String get human_verif_step1_desc =>
      'Realizarás un PIX de R\$ 1,00 a nuestra clave. El monto se devolverá inmediatamente después del pago.';

  @override
  String get human_verif_step2_title => 'Recibe el código';

  @override
  String get human_verif_step2_desc =>
      'Recibirás el monto de vuelta junto con un código único en el mensaje.';

  @override
  String get human_verif_step3_title => 'Valida tu identidad';

  @override
  String get human_verif_step3_desc =>
      'Ingresa el código recibido para confirmar que eres humano.';

  @override
  String get human_verif_payment_title => 'Pago de Verificación';

  @override
  String get human_verif_time_remaining_prefix => 'Tienes ';

  @override
  String get human_verif_minutes_and => 'minutos y ';

  @override
  String get human_verif_seconds => 'segundos ';

  @override
  String get human_verif_to_pay => 'para completar el pago.';

  @override
  String get human_verif_pix_key => 'Clave PIX';

  @override
  String get human_verif_time_expired_title => 'Tiempo Agotado';

  @override
  String get human_verif_time_expired_body =>
      'El plazo para realizar el pago ha expirado. Inténtalo de nuevo.';

  @override
  String get human_verif_after_payment =>
      'Después del pago, recibirás un código en el mensaje del PIX de retorno.';

  @override
  String get human_verif_already_paid => 'Ya hice el pago';

  @override
  String get human_verif_code_title => 'Validar Código';

  @override
  String get human_verif_code_prompt_prefix => 'Ingresa el ';

  @override
  String get human_verif_code_word => 'código';

  @override
  String get human_verif_code_body =>
      'Ingresa el código de 6 dígitos que recibiste en el mensaje del PIX de retorno.';

  @override
  String get human_verif_code_invalid => 'Código inválido. Inténtalo de nuevo.';

  @override
  String get human_verif_code_help =>
      'Verifica el campo de mensaje del PIX que recibiste de vuelta.';

  @override
  String get human_verif_back_to_payment => 'Volver al pago';

  @override
  String get phone_verif_title => 'Verificación';

  @override
  String get phone_verif_humanity_title => 'Verificación de Humanidad';

  @override
  String get phone_verif_humanity_body =>
      'Para garantizar la seguridad, debemos confirmar que eres una persona real. El número de teléfono solo se usará para enviar un código de verificación. Ningún dato será almacenado ni vinculado a tu billetera.';

  @override
  String get phone_verif_method_title => 'Elegir Método';

  @override
  String get phone_verif_inform_prefix => 'Indica tu ';

  @override
  String get phone_verif_phone_number => 'número de teléfono';

  @override
  String get phone_verif_method_subtitle =>
      'Elige cómo deseas recibir el código de verificación';

  @override
  String get phone_verif_number_label => 'Número';

  @override
  String get phone_verif_number_hint => 'Ingresa tu número';

  @override
  String get phone_verif_send_code => 'Enviar código';

  @override
  String get phone_verif_code_title => 'Confirmar Código';

  @override
  String get phone_verif_code_prompt_prefix => 'Ingresa el ';

  @override
  String get phone_verif_code_word => 'código recibido';

  @override
  String phone_verif_code_body(String phone) {
    return 'Enviamos un código de 6 dígitos al $phone vía Telegram.';
  }

  @override
  String get phone_verif_verify => 'Verificar';

  @override
  String phone_verif_resend_in(String seconds) {
    return 'Reenviar en 00:$seconds';
  }

  @override
  String get phone_verif_resend_code => 'Reenviar código';

  @override
  String get refund_screen_title => 'Reembolso de Transacción';

  @override
  String get refund_available_title => 'Reembolsos Disponibles';

  @override
  String refund_retry_progress(int current, int max) {
    return 'Intento $current de $max';
  }

  @override
  String get refund_loading_long => 'Espera, esto puede demorar un poco...';

  @override
  String get refund_empty_title => 'Sin Reembolsos Disponibles';

  @override
  String get refund_empty_body =>
      'No tienes transacciones pendientes de reembolso.';

  @override
  String get refund_pull_to_refresh => 'Desliza hacia abajo para actualizar';

  @override
  String get refund_speed_title => 'Velocidad de la Transacción';

  @override
  String get refund_insufficient_for_fee =>
      'Fondos insuficientes para cubrir la tarifa de transacción';

  @override
  String refund_fee_load_error(String error) {
    return 'Error al obtener tarifas: $error';
  }

  @override
  String get refund_calculating_fees => 'Calculando tarifas...';

  @override
  String get refund_amount_too_small =>
      'Monto demasiado pequeño para cubrir las tarifas de transacción';

  @override
  String get refund_confirm_button => 'Confirmar Reembolso';

  @override
  String refund_process_error(String error) {
    return 'Error al procesar el reembolso: $error';
  }

  @override
  String get refund_none_found => 'No se encontraron swaps reembolsables';

  @override
  String get refund_details_title => 'Detalles del Reembolso';

  @override
  String get refund_auto_send_info =>
      'No te preocupes, el reembolso en Bitcoin se enviará automáticamente a la dirección de tu billetera.';

  @override
  String get refund_info_title => 'Información del Reembolso';

  @override
  String get refund_label_amount => 'Valor';

  @override
  String get refund_label_transaction => 'Transacción';

  @override
  String get refund_label_date => 'Fecha';

  @override
  String get refund_label_refund_amount => 'Valor del Reembolso';

  @override
  String get refund_address_label => 'Dirección Bitcoin';

  @override
  String get refund_address_hint => 'Ingresa la dirección Bitcoin';

  @override
  String get refund_address_required =>
      'Por favor, ingresa una dirección Bitcoin';

  @override
  String get refund_address_invalid => 'Dirección Bitcoin inválida';

  @override
  String get refund_address_invalid_long =>
      'Dirección Bitcoin inválida. Usa una dirección válida (ej: 1..., 3..., bc1...)';

  @override
  String get refund_status_pending => 'Pendiente';

  @override
  String get refund_status_available => 'Disponible';

  @override
  String get refund_action_retransmit => 'Retransmitir';

  @override
  String get refund_speed_select_title =>
      'Selecciona la velocidad de la transacción';

  @override
  String get refund_amount_too_small_short =>
      'Monto demasiado pequeño para cubrir las tarifas';

  @override
  String get refund_fee_label_economy => 'Economía';

  @override
  String get refund_fee_label_standard => 'Estándar';

  @override
  String get refund_fee_label_fast => 'Rápido';

  @override
  String get refund_fee_label_urgent => 'Urgente';

  @override
  String get refund_fee_time_24h => '~24 horas';

  @override
  String get refund_fee_time_1h => '~1 hora';

  @override
  String get refund_fee_time_30m => '~30 minutos';

  @override
  String get refund_fee_time_10m => '~10 minutos';

  @override
  String refund_fee_rate(int rate) {
    return 'Tarifa: $rate sat/vB';
  }

  @override
  String refund_fee_total(String amount) {
    return 'Total: $amount sats';
  }

  @override
  String get refund_success_title => '¡Reembolso Iniciado!';

  @override
  String get refund_success_body =>
      'Tu reembolso ha sido procesado con éxito. Pronto los fondos estarán disponibles en la dirección informada.';

  @override
  String get refund_success_amount_label => 'Valor Reembolsado';

  @override
  String get refund_success_txid_label => 'Transaction ID';

  @override
  String get refund_success_back_dashboard => 'Volver al Dashboard';

  @override
  String get refund_test_title => '🧪 Prueba de Refund';

  @override
  String get refund_test_heading => 'Modo de Prueba - Refund';

  @override
  String get refund_test_description =>
      'Usa esta pantalla para probar el flujo completo de refund con datos simulados, sin necesidad de transacciones reales.';

  @override
  String get refund_test_button_mock => 'Probar con Datos Mock';

  @override
  String get refund_test_button_real_sdk => 'Probar con SDK Real';

  @override
  String get refund_test_mock_data_title => 'Datos Mock Incluidos';

  @override
  String get refund_test_mock_item_swaps => '• 3 swaps reembolsables';

  @override
  String get refund_test_mock_item_amounts =>
      '• Valores: 0.001, 0.0025, 0.0005 BTC';

  @override
  String get refund_test_mock_item_fees => '• 4 opciones de tarifa diferentes';

  @override
  String get refund_test_mock_item_address => '• Dirección Bitcoin pre-llenada';

  @override
  String get refund_test_mock_item_success =>
      '• Simula éxito en el 90% de los casos';

  @override
  String get refund_test_advanced_title => '🧪 Prueba de Refund Avanzada';

  @override
  String get refund_test_clear_tooltip => 'Limpiar transacciones mock';

  @override
  String get refund_test_cleared_snack => 'Transacciones mockeadas eliminadas';

  @override
  String get refund_test_advanced_heading =>
      'Prueba de Refund con\nTransacciones Reales';

  @override
  String get refund_test_advanced_description =>
      'Simula transacciones Peg In refundables basadas en\ndatos reales para probar el flujo completo de reembolso.';

  @override
  String get refund_test_load_mock_button => 'Cargar Transacciones Mock';

  @override
  String refund_test_loaded_snack(int count) {
    return '$count transacciones mockeadas cargadas';
  }

  @override
  String refund_test_mock_list_title(int count) {
    return 'Transacciones Mockeadas ($count)';
  }

  @override
  String get refund_test_flow_button => 'Probar Flujo de Refund (Mock SDK)';

  @override
  String get refund_test_real_tx_title => 'Sobre la Transacción Real';

  @override
  String get refund_test_real_tx_type => '🔹 Tipo: Peg In (BTC → L-BTC)';

  @override
  String get refund_test_real_tx_id => '🔹 TX ID: 5e2159e9b5fbf7023b2800...';

  @override
  String get refund_test_real_tx_sent =>
      '🔹 Valor enviado: 52574 sats (402 sats de tarifa)';

  @override
  String get refund_test_real_tx_expected =>
      '🔹 Valor esperado: 52172 sats (L-BTC)';

  @override
  String get refund_test_real_tx_date => '🔹 Fecha: 04/02/2026 a las 00:17:10';

  @override
  String get refund_test_real_tx_lockup =>
      '🔹 Lockup TX: 2622dd4f5a1c69f7cea5...';

  @override
  String get refund_test_real_tx_address =>
      '🔹 Dirección: bc1p62e2r4jnr3v985uqk...';

  @override
  String get refund_test_real_tx_warning =>
      'Status: REFUNDABLE\nEsta transacción falló y los fondos pueden ser reembolsados a la dirección Bitcoin original.';

  @override
  String get refund_test_badge_refundable => 'REFUNDABLE';

  @override
  String get refund_test_badge_confirmed => 'CONFIRMED';

  @override
  String refund_test_card_amount(String amount) {
    return 'Valor: $amount sats';
  }

  @override
  String refund_test_card_id(String id) {
    return 'ID: $id';
  }

  @override
  String refund_test_card_to(String address) {
    return 'Para: $address';
  }

  @override
  String get qr_scanner_searching => 'Buscando QR Code...';

  @override
  String get qr_scanner_found => '¡QR Code encontrado!';

  @override
  String get qr_scanner_position_hint =>
      'Coloca el QR dentro del área destacada';

  @override
  String get qr_scanner_supported_networks => 'Bitcoin • Liquid';

  @override
  String get qr_scanner_flash_label => 'Flash';

  @override
  String get qr_scanner_camera_label => 'Cámara';

  @override
  String get qr_validation_empty => 'QR code vacío';

  @override
  String get qr_validation_unrecognized => 'Formato de QR code no reconocido';

  @override
  String get qr_validation_liquid_invalid =>
      'Dirección Liquid inválida en el QR code';

  @override
  String get qr_validation_liquid_format_error =>
      'Error al procesar QR Liquid: formato inválido';

  @override
  String get qr_validation_bitcoin_invalid =>
      'Dirección Bitcoin inválida en el QR code';

  @override
  String get qr_validation_bitcoin_format_error =>
      'Error al procesar QR Bitcoin: formato inválido';

  @override
  String get qr_validation_lightning_unsupported =>
      'Los pagos Lightning (facturas y LNURL) no son compatibles. Usa una dirección Bitcoin o Liquid.';

  @override
  String get qr_validation_unsupported_asset =>
      'Esta solicitud de pago pide un activo que Mooze no admite.';

  @override
  String get qr_validation_invalid_amount =>
      'El monto de esta solicitud de pago no es válido.';

  @override
  String get qr_validation_unsupported_requirement =>
      'Esta solicitud de pago tiene un requisito que Mooze no admite.';

  @override
  String get qr_validation_invalid_default => 'QR code inválido';

  @override
  String get tx_sent_title => '¡Transacción Enviada!';

  @override
  String tx_sent_subtitle(String ticker) {
    return 'Tu $ticker fue enviado con éxito';
  }

  @override
  String get tx_sent_status_label => 'Enviado';

  @override
  String get tx_sent_track_history =>
      'Puedes seguir el estado en la sección de historial.';

  @override
  String get setup_first_access_title => '¿Cómo quieres comenzar?';

  @override
  String get setup_first_access_subtitle =>
      'Puedes crear una nueva billetera protegida por ti, o importar una existente con tu clave.';

  @override
  String get setup_create_wallet_appbar => 'Crear billetera';

  @override
  String get setup_seed_length_title => 'Selecciona el tamaño de la ';

  @override
  String get setup_seed_length_highlight => 'frase semilla';

  @override
  String get setup_seed_length_subtitle =>
      'Puedes crear tu billetera con 12 o 24 palabras. Ambas son seguras, pero cada opción tiene su nivel de practicidad y protección.';

  @override
  String get setup_seed_12_title => '12 Palabras';

  @override
  String get setup_seed_12_desc =>
      'Más práctica y rápida de configurar. Recomendada para principiantes o quienes prefieren simplicidad sin renunciar a la seguridad.';

  @override
  String get setup_seed_24_title => '24 Palabras (recomendado)';

  @override
  String get setup_seed_24_desc =>
      'Brinda más seguridad. Recomendada para quienes desean proteger valores mayores o buscan la máxima seguridad.';

  @override
  String get setup_generate_seed_button => 'Generar frase de recuperación';

  @override
  String get setup_confirm_seed_appbar => 'Confirma tu frase';

  @override
  String setup_confirm_seed_step(int step, int total) {
    return 'Paso $step de $total';
  }

  @override
  String get setup_confirm_seed_question => '¿Cuál es la palabra ';

  @override
  String setup_confirm_seed_question_position(int position) {
    return 'n.º $position?';
  }

  @override
  String get setup_confirm_seed_question_subtitle =>
      'Revisa tu anotación y toca la palabra que falta.';

  @override
  String setup_confirm_seed_blank(int position) {
    return 'Palabra $position, en blanco';
  }

  @override
  String get setup_confirm_seed_right => 'Palabra correcta';

  @override
  String get setup_confirm_seed_done_title => 'Frase ';

  @override
  String get setup_confirm_seed_done_highlight => 'confirmada';

  @override
  String get setup_confirm_seed_done_subtitle =>
      'Ahora crea el PIN que protege tu billetera en este dispositivo.';

  @override
  String setup_confirm_seed_missed(int position) {
    return 'La palabra n.º $position no coincide. Compara tu anotación con la frase de abajo e inténtalo de nuevo.';
  }

  @override
  String get setup_phrase_save_error =>
      'No se pudo guardar la frase de recuperación en este dispositivo.';

  @override
  String setup_seed_word_label(int position) {
    return 'Palabra #$position: ';
  }

  @override
  String get setup_import_appbar => 'Importar Billetera';

  @override
  String get setup_import_restart_tooltip => 'Reiniciar';

  @override
  String get setup_import_instruction_title =>
      'Ingresa tu frase de recuperación';

  @override
  String get setup_import_instruction_body =>
      'Las 12 o 24 palabras, en el orden en que las anotaste. Las sugerencias aparecen mientras escribes.';

  @override
  String get setup_import_seed_valid => '¡Frase válida! Lista para importar.';

  @override
  String get setup_import_checksum_invalid =>
      'Alguna palabra no coincide. Revisa el orden y la ortografía.';

  @override
  String get setup_import_tip =>
      'Tip: toca espacio para aceptar la primera sugerencia.';

  @override
  String get setup_import_button => 'Importar Billetera';

  @override
  String get setup_import_scan_seedqr => 'Escanear SeedQR';

  @override
  String get seedqr_scan_detail =>
      'SeedQR, CompactSeedQR o un QR con las palabras de la frase';

  @override
  String get seedqr_scan_unavailable =>
      'No se pudo usar la cámara. Vuelve y escribe las palabras de la frase.';

  @override
  String get seedqr_error_unsupported =>
      'Este código no trae una frase de recuperación que la app pueda leer.';

  @override
  String get seedqr_error_invalid =>
      'Las palabras de este código no forman una frase de recuperación válida.';

  @override
  String get setup_import_cleanup_warning =>
      'Aviso: Algunos archivos antiguos no se pudieron eliminar. La app puede necesitar reiniciarse.';

  @override
  String get setup_clipboard_detected_title => 'Frase semilla detectada';

  @override
  String get setup_clipboard_detected_body =>
      'Detectamos una frase en el portapapeles';

  @override
  String get setup_clipboard_paste_button => 'Pegar';

  @override
  String get setup_clipboard_ignore_button => 'Ignorar';

  @override
  String setup_input_hint_press_space(String word) {
    return 'Presiona espacio para confirmar \"$word\"';
  }

  @override
  String get setup_input_hint_default => 'Escribe una palabra…';

  @override
  String get setup_progress_label => 'Progreso';

  @override
  String setup_progress_count(int count, int target) {
    return '$count/$target palabras';
  }

  @override
  String setup_seed_invalid_word(String word) {
    return 'Palabra inválida: $word';
  }

  @override
  String setup_seed_wrong_count(int count) {
    return 'La frase debe tener 12, 15, 18, 21 o 24 palabras. Encontradas: $count';
  }

  @override
  String setup_seed_invalid_words_list(String list) {
    return 'Palabras inválidas: $list';
  }

  @override
  String get setup_seed_invalid_checksum =>
      'Frase inválida. Verifica el checksum.';

  @override
  String get wallet_import_msg_processing => 'Procesando...';

  @override
  String get wallet_import_msg_verifying => 'Verificando datos...';

  @override
  String get wallet_import_msg_initializing => 'Inicializando billetera...';

  @override
  String get wallet_import_phase_platform => 'Inicializando plataforma...';

  @override
  String get wallet_import_phase_database => 'Preparando base de datos...';

  @override
  String get wallet_import_phase_credentials => 'Cargando credenciales...';

  @override
  String get wallet_import_phase_connecting => 'Conectando a las redes...';

  @override
  String get wallet_import_phase_authenticating => 'Autenticando sesión...';

  @override
  String get wallet_import_phase_finalizing => 'Finalizando billetera...';

  @override
  String get wallet_import_msg_loading_balances => 'Cargando saldos...';

  @override
  String get wallet_import_msg_loading_transactions =>
      'Cargando transacciones...';

  @override
  String get wallet_import_msg_completed => 'Importación completada ✓';

  @override
  String wallet_import_msg_synced(String name) {
    return '$name sincronizado ✓';
  }

  @override
  String wallet_import_msg_resynced(String name) {
    return '$name - resincronizando...';
  }

  @override
  String get wallet_import_datasource_liquid => 'Liquid Network';

  @override
  String get wallet_import_datasource_bitcoin => 'Bitcoin';

  @override
  String get wallet_import_datasource_lightning => 'Lightning';

  @override
  String get wallet_import_error_reconnecting => 'Intentando reconectar...';

  @override
  String get wallet_import_error_load_data => 'Error al cargar datos';

  @override
  String get wallet_import_error_connection => 'Error de conexión';

  @override
  String get wallet_import_error_servers =>
      'Error al conectar con los servidores';

  @override
  String get wallet_import_error_servers_unavailable =>
      'Servidores no disponibles';

  @override
  String get wallet_import_error_generic => 'Error en la importación';

  @override
  String get wallet_import_error_occurred => 'Ocurrió un error';

  @override
  String wallet_import_error_reconnecting_count(String current, String max) {
    return 'Reconectando ($current/$max)';
  }

  @override
  String get wallet_import_error_reconnecting_servers =>
      'Intentando reconectar a los servidores...';

  @override
  String get wallet_import_error_no_connection =>
      'No se pudo conectar con los servidores.\nVerifica tu conexión e intenta de nuevo.';

  @override
  String get wallet_import_error_servers_long =>
      'Error al conectar con los servidores.\nIntenta de nuevo.';

  @override
  String get wallet_import_error_internet =>
      'Error de conexión.\nVerifica tu internet.';

  @override
  String get wallet_import_error_wallet_data =>
      'Error al cargar datos de la billetera.';

  @override
  String get wallet_import_error_unknown => 'Error desconocido';

  @override
  String get wallet_open_step_opening => 'Abriendo tu billetera';

  @override
  String get wallet_open_step_connecting => 'Conectando de forma segura';

  @override
  String get wallet_open_step_syncing => 'Buscando tus saldos';

  @override
  String get wallet_open_step_done => '¡Todo listo!';

  @override
  String get wallet_open_hint => 'Esto solo toma unos instantes.';

  @override
  String get wallet_open_hint_slow =>
      'La primera vez puede tardar un poco más.';

  @override
  String get wallet_open_retrying => 'La conexión falló. Intentando de nuevo…';

  @override
  String get wallet_open_error_title => 'No pudimos abrir tu billetera';

  @override
  String get wallet_open_error_connection =>
      'Revisa tu conexión a internet e inténtalo de nuevo.';

  @override
  String get wallet_open_error_generic =>
      'Algo salió mal al abrir tu billetera. Inténtalo de nuevo en unos instantes.';

  @override
  String get wallet_open_error_missing =>
      'No encontramos tu frase de recuperación en este dispositivo. Importa tu billetera de nuevo para continuar.';

  @override
  String get wallet_open_import_again => 'Importar de nuevo';

  @override
  String get wallet_open_step_partial => 'Tu billetera está abierta';

  @override
  String get wallet_open_partial_hint =>
      'Los saldos de Liquid todavía no llegaron. La app lo intenta de nuevo sola.';

  @override
  String wallet_import_progress_addresses(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Buscando tus direcciones: $countString verificadas';
  }

  @override
  String wallet_import_progress_transactions(int done, int total) {
    final intl.NumberFormat doneNumberFormat = intl.NumberFormat.decimalPattern(
      localeName,
    );
    final String doneString = doneNumberFormat.format(done);
    final intl.NumberFormat totalNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String totalString = totalNumberFormat.format(total);

    return 'Descargando transacciones: $doneString de $totalString';
  }

  @override
  String wallet_import_progress_opening(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Abriendo los valores de $countString transacciones';
  }

  @override
  String wallet_import_progress_saving(int done, int total) {
    final intl.NumberFormat doneNumberFormat = intl.NumberFormat.decimalPattern(
      localeName,
    );
    final String doneString = doneNumberFormat.format(done);
    final intl.NumberFormat totalNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String totalString = totalNumberFormat.format(total);

    return 'Guardando en este dispositivo: $doneString de $totalString';
  }

  @override
  String get wallet_import_progress_saving_start =>
      'Guardando en este dispositivo';

  @override
  String get wallet_import_keep_open =>
      'Tu historial es grande. Deja la app abierta hasta que termine.';

  @override
  String get wallet_import_open_now => 'Abrir la billetera ahora';

  @override
  String get wallet_balance_importing => 'Importando Liquid';

  @override
  String get wallet_delete_step_deleting => 'Eliminando tu billetera';

  @override
  String get wallet_delete_hint =>
      'No cierres la app. Esto solo toma unos instantes.';

  @override
  String get wallet_delete_step_done => 'Billetera eliminada';

  @override
  String get wallet_delete_done_hint =>
      'Puedes crear o importar una billetera cuando quieras.';

  @override
  String get wallet_delete_error_title => 'No pudimos eliminar tu billetera';

  @override
  String get wallet_delete_error_body =>
      'Algo salió mal en el camino. Inténtalo de nuevo en unos instantes.';

  @override
  String get wallet_delete_partial_title =>
      'Algunos datos no se pudieron eliminar';

  @override
  String get wallet_delete_partial_body =>
      'Tu billetera fue eliminada, pero parte de sus datos sigue en este dispositivo. Inténtalo de nuevo para eliminarlos.';

  @override
  String get send_pix_appbar => 'Enviar PIX';

  @override
  String get send_pix_qr_title => 'Escanear QR Code PIX';

  @override
  String get send_pix_empty_key_error => 'Escribe o escanea una clave PIX';

  @override
  String get send_pix_insert_key => 'Ingresa la clave PIX';

  @override
  String get send_pix_paste_or_scan => 'Pega la clave o escanea el QR Code';

  @override
  String get send_pix_key_label => 'Clave PIX';

  @override
  String get send_pix_key_hint => 'ejemplo@email.com o clave aleatoria';

  @override
  String get send_pix_accepted_types => 'Tipos de clave aceptados:';

  @override
  String get send_pix_type_email => 'Correo';

  @override
  String get send_pix_type_phone => 'Teléfono';

  @override
  String get send_pix_type_cpf_cnpj => 'CPF/CNPJ';

  @override
  String get cpf_screen_title => 'Identificación del pagador';

  @override
  String get cpf_screen_subtitle =>
      'Ingresa el CPF o CNPJ del pagador para generar el código QR de Pix.';

  @override
  String get cpf_field_label => 'CPF / CNPJ';

  @override
  String get cpf_field_hint => '000.000.000-00';

  @override
  String get cpf_error_required => 'Ingresa el CPF';

  @override
  String get cpf_error_incomplete => 'Ingresa un CPF o CNPJ válido';

  @override
  String get cpf_error_invalid => 'CPF o CNPJ inválido';

  @override
  String get cpf_continue => 'Continuar';

  @override
  String get cpf_save_as_favorite => 'Guardar como favorito';

  @override
  String get cpf_save_this_payer => 'Guardar este pagador';

  @override
  String get cpf_favorite_label => 'Nombre del pagador';

  @override
  String get cpf_favorite_label_hint => 'Ej.: Juan Pérez';

  @override
  String get cpf_favorites_title => 'Pagadores favoritos';

  @override
  String get cpf_favorites_empty_title => 'Ningún pagador guardado';

  @override
  String get cpf_favorites_empty_subtitle =>
      'Agrega un pagador para reutilizar su CPF en próximos cobros.';

  @override
  String get cpf_favorites_empty_own_title => 'Tus depósitos';

  @override
  String get cpf_favorites_empty_own_body =>
      'Registra al titular de la cuenta que paga tus depósitos y márcalo como \"Mi usuario\".';

  @override
  String get cpf_favorites_empty_others_title => 'Quien te paga';

  @override
  String get cpf_favorites_add => 'Agregar pagador';

  @override
  String get cpf_favorites_use_another => 'Usar otro CPF';

  @override
  String get cpf_favorites_remove => 'Eliminar';

  @override
  String get cpf_favorites_section => 'Pagadores guardados';

  @override
  String get cpf_favorites_view_all => 'Ver todos';

  @override
  String get cpf_or_enter_manually => 'O ingresa un CPF';

  @override
  String get cpf_favorites_label_required => 'Ingresa un nombre';

  @override
  String get cpf_favorites_duplicate => 'Este CPF ya está guardado';

  @override
  String get cpf_favorites_add_title => 'Agregar pagador';

  @override
  String get cpf_favorites_edit_title => 'Editar pagador';

  @override
  String get cpf_favorites_save => 'Guardar';

  @override
  String get cpf_favorites_search_hint => 'Buscar por nombre';

  @override
  String get cpf_favorites_search_empty => 'Ningún pagador encontrado';

  @override
  String get cpf_favorites_edit => 'Editar';

  @override
  String get cpf_favorites_actions => 'Acciones';

  @override
  String get cpf_favorites_own_badge => 'Mi usuario';

  @override
  String get cpf_favorites_own_mark => 'Marcar como mi usuario';

  @override
  String get cpf_favorites_own_unmark => 'Desmarcar mi usuario';

  @override
  String cpf_favorites_own_marked(String name) {
    return '$name ahora es su usuario en los depósitos.';
  }

  @override
  String get cpf_favorites_own_unmarked =>
      'Sin un pagador marcado como \"Mi usuario\", no es posible depositar.';

  @override
  String get cpf_favorites_own_hint =>
      'Marque como \"Mi usuario\" al titular de la cuenta bancaria que paga sus depósitos. Los depósitos usan su CPF/CNPJ y solo comienzan con un pagador marcado.';

  @override
  String get cpf_favorites_own_check_title => 'Este pagador soy yo';

  @override
  String get cpf_favorites_own_check_subtitle =>
      'Lo marca como \"Mi usuario\": sus depósitos pasan a usar este CPF/CNPJ.';

  @override
  String get cpf_favorites_error => 'No se pudieron cargar los pagadores';

  @override
  String get cpf_favorites_save_error =>
      'No fue posible guardar el pagador. Inténtelo de nuevo.';

  @override
  String get cpf_favorites_removed => 'Pagador eliminado';

  @override
  String get cpf_favorites_delete_title => '¿Eliminar pagador?';

  @override
  String cpf_favorites_delete_body(String label) {
    return '¿Eliminar a $label de los pagadores favoritos?';
  }

  @override
  String get cpf_payment_warning =>
      'Utilice una cuenta Pix vinculada al CPF informado. Los pagos realizados desde una cuenta con una titularidad diferente serán rechazados.';

  @override
  String get cpf_privacy_notice =>
      'El CPF/CNPJ se guarda de forma protegida en este dispositivo y agiliza la generación de depósitos Pix a nombre del titular.';

  @override
  String get cpf_payer_privacy_notice =>
      'El CPF/CNPJ del pagador solo se usa para generar este código QR. Si guardas al pagador, queda guardado de forma protegida en este dispositivo.';

  @override
  String get send_pix_type_random => 'Clave aleatoria';

  @override
  String get send_pix_lightning_info =>
      'Pago instantáneo usando Lightning Network';

  @override
  String get swap_success_title => '¡Swap Realizado!';

  @override
  String get swap_success_body =>
      'Tu transacción fue procesada con éxito, en instantes el saldo estará disponible en tu billetera.';

  @override
  String get swap_success_dialog_txid_copied => '¡TX ID copiado!';

  @override
  String get send_pix_success_title => '¡PIX Enviado!';

  @override
  String get send_pix_success_body => '¡Tu pago PIX fue realizado con éxito!';

  @override
  String get send_pix_success_value_sent => 'Valor enviado';

  @override
  String get send_pix_success_recipient_info =>
      'El destinatario ya puede verificar la recepción del PIX.';

  @override
  String get pix_deposit_status_pending_label => 'Pago Pendiente';

  @override
  String get pix_deposit_status_under_review_label => 'Revisión bancaria';

  @override
  String get pix_deposit_status_processing_1_2_label => 'Procesando 1/2';

  @override
  String get pix_deposit_status_under_analysis_label => 'En análisis';

  @override
  String get pix_deposit_status_processing_2_2_label => 'Procesando 2/2';

  @override
  String get pix_deposit_status_finished_label => 'Enviado';

  @override
  String get pix_deposit_status_expired_label => 'Expirado';

  @override
  String get pix_deposit_status_refunded_label => 'Pago reembolsado';

  @override
  String get pix_deposit_status_med_label => 'Disputado - MED';

  @override
  String get pix_deposit_status_processing_refund_1_3_label =>
      'Reembolsando 1/3';

  @override
  String get pix_deposit_status_processing_refund_2_3_label =>
      'Reembolsando 2/3';

  @override
  String get pix_deposit_status_processing_refund_3_3_label =>
      'Reembolsando 3/3';

  @override
  String get pix_deposit_status_completed_label => 'Completado';

  @override
  String get pix_deposit_status_unknown_label => 'Revisión manual';

  @override
  String get pix_deposit_status_waiting_confirmation_label =>
      'Esperando confirmación';

  @override
  String get pix_deposit_status_pending_plural => 'Pagos Pendientes';

  @override
  String get pix_deposit_status_under_review_plural => 'En Análisis';

  @override
  String get pix_deposit_status_processing_plural => 'Procesando';

  @override
  String get pix_deposit_status_in_transit_plural => 'En camino';

  @override
  String get pix_deposit_status_under_analysis_plural => 'En análisis';

  @override
  String get pix_deposit_status_finished_plural => 'Enviados';

  @override
  String get pix_deposit_status_expired_plural => 'Expirados';

  @override
  String get pix_deposit_status_refunded_plural => 'Pagos reembolsados';

  @override
  String get pix_deposit_status_processing_refunds_plural =>
      'Procesando reembolsos';

  @override
  String get pix_deposit_status_completed_plural => 'Completados';

  @override
  String get swap_error_processing =>
      'Espera unos instantes antes de hacer otro swap. Tu transacción anterior aún se está procesando.';

  @override
  String swap_error_insufficient_balance_detailed(int available, int required) {
    return 'Saldo insuficiente para este swap. Disponible: $available sats. Necesario (enviado + tarifas): $required sats.';
  }

  @override
  String get swap_error_no_active_quote => 'Ninguna cotización activa';

  @override
  String get swap_error_timeout =>
      'Timeout: La operación tardó demasiado. Intenta de nuevo.';

  @override
  String get swap_error_pset_rejected =>
      'La oferta del intercambio no coincidía con la cotización. No se firmó nada.';

  @override
  String tx_unknown_asset_title(String prefix) {
    return 'Activo desconocido · $prefix';
  }

  @override
  String tx_unknown_asset_amount(String amount) {
    return '$amount unidades';
  }

  @override
  String get tx_unknown_assets_section => 'Activos no reconocidos';

  @override
  String get swap_error_unexpected =>
      'No se pudo completar el intercambio ahora. Inténtalo de nuevo.';

  @override
  String get tx_refund_failed_title => 'Transacción Fallida';

  @override
  String get tx_refund_failed_body =>
      'Tu transacción de peg-in no pudo completarse. Al hacer clic en OK, tus bitcoins serán devueltos a tu billetera onchain.';

  @override
  String get tx_refund_status_label => 'Estado';

  @override
  String get tx_refund_status_failed => 'Fallida';

  @override
  String get tx_refund_address_label => 'Dirección Bitcoin para Reembolso';

  @override
  String get tx_refund_address_hint => 'Ingresa la dirección Bitcoin';

  @override
  String get tx_refund_address_auto =>
      'Dirección generada automáticamente desde tu billetera';

  @override
  String get tx_refund_fees_fallback_warning =>
      'Usando tarifas estimadas (API temporalmente no disponible)';

  @override
  String get tx_refund_screen_deprecated =>
      'Esta pantalla está obsoleta. Por favor, usa el nuevo flujo de reembolso.';

  @override
  String get tx_refund_dialog_title => 'Reembolso Iniciado';

  @override
  String get tx_refund_dialog_body => '¡Tu reembolso fue procesado con éxito!';

  @override
  String get tx_refund_dialog_txid_label => 'TX ID:';

  @override
  String get human_verif_success_title => '¡Humanidad Confirmada!';

  @override
  String get human_verif_success_body =>
      'Tu identidad fue verificada con éxito. Ahora puedes usar todos los recursos de la plataforma.';

  @override
  String get human_verif_success_card_title => 'Verificación completa';

  @override
  String get human_verif_success_card_body => 'Eres una persona real';

  @override
  String get human_verif_success_refund_info =>
      'Tu PIX de R\$ 1,00 fue devuelto con éxito.';

  @override
  String get pix_received_title => '¡PIX Recibido!';

  @override
  String get pix_received_body => 'Tu depósito está siendo procesado';

  @override
  String get pix_deposit_id_label => 'ID del Depósito';

  @override
  String get pix_main_tab_receive => 'Recibir';

  @override
  String get pix_main_tab_send => 'Enviar';

  @override
  String get pix_info_title => 'Información sobre PIX';

  @override
  String get pix_info_processing_title => 'Plazo de procesamiento';

  @override
  String get pix_info_processing_body =>
      'Los pagos vía PIX pueden ser procesados en hasta 72 horas hábiles después de la confirmación.';

  @override
  String get pix_info_lbtc_variation_title => 'Variación de cambio (L-BTC)';

  @override
  String get pix_info_lbtc_variation_body =>
      'Al elegir recibir en L-BTC, el valor final puede variar debido a la cotización al momento de la conversión. Puedes recibir más o menos de lo calculado.';

  @override
  String get pix_info_fees_title => 'Sobre las tarifas';

  @override
  String get pix_info_fees_body =>
      'Las tarifas varían según el valor de la transacción. Valores menores tienen tarifas fijas, valores mayores tienen tarifas porcentuales decrecientes.';

  @override
  String get pix_info_fees_button => 'Ver detalles de tarifas';

  @override
  String get pix_limits_title => 'Límites de Pago';

  @override
  String get pix_limits_intro => 'Entiende cómo funcionan los pagos PIX:';

  @override
  String get pix_limits_initial_label => 'Límite Inicial';

  @override
  String get pix_limits_initial_value => 'R\$ 20,00';

  @override
  String get pix_limits_max_label => 'Límite Máximo';

  @override
  String get pix_limits_max_value => 'R\$ 3.000,00';

  @override
  String get pix_limits_explanation =>
      'A lo largo de los pagos efectuados, tus límites de transacción pueden evolucionar hasta el límite máximo de R\$ 3.000,00 por transacción, según tu puntuación de confianza en el aplicativo Mooze.';

  @override
  String get pix_limits_trust_info =>
      'Consulta tus niveles de confianza en el menú, opción \"Nivel de la billetera\".';

  @override
  String get pix_limits_increase_info =>
      'Para aumentar tus límites, el uso frecuente de pagos los elevará gradualmente.';

  @override
  String pix_limits_button_understood_countdown(int seconds) {
    return 'Entendido ($seconds)';
  }

  @override
  String get swap_pending_dialog_title => 'Transacción Pendiente';

  @override
  String get refund_mock_simulation_error =>
      'Error simulado: Falla en la transmisión de la transacción';

  @override
  String get merchant_welcome_title => 'Bienvenido al Modo Comerciante';

  @override
  String get merchant_welcome_body =>
      'Aquí vendes y cobras a tus clientes por Pix. Veamos cómo funciona, paso a paso.';

  @override
  String get merchant_step_enter_value_title => 'Escribe el monto';

  @override
  String get merchant_step_enter_value_body =>
      'Usa el teclado para escribir cuánto va a pagar el cliente. Pusimos R\$ 20,00 de ejemplo.';

  @override
  String get merchant_step_add_value_title => 'Sumar a la venta';

  @override
  String get merchant_step_add_value_body =>
      'El botón + suma el monto a la venta. Toca Siguiente y mira cómo cambia el total arriba.';

  @override
  String get merchant_keypad_add_label => 'Agregar monto';

  @override
  String get merchant_step_items_tab_title => 'Tus productos';

  @override
  String get merchant_step_items_tab_body =>
      'En esta pestaña están los productos que vendes, cada uno con nombre y precio.';

  @override
  String get merchant_step_create_product_title => 'Crear producto';

  @override
  String get merchant_step_create_product_body =>
      'Toca + para crear un producto. Toca Siguiente y creamos uno de ejemplo: Producto 01, de R\$ 21,00.';

  @override
  String get merchant_step_edit_delete_title => 'Editar o eliminar';

  @override
  String get merchant_step_edit_delete_body =>
      'Desliza el producto hacia la izquierda para editarlo o eliminarlo.';

  @override
  String get merchant_step_finalize_title => 'Finalizar venta';

  @override
  String get merchant_step_finalize_body =>
      'Cuando la venta llegue a R\$ 20,00 como mínimo, toca aquí para cobrarle al cliente.';

  @override
  String get merchant_step_clear_cart_title => 'Vaciar la venta';

  @override
  String get merchant_step_clear_cart_body =>
      'Para empezar de nuevo, toca aquí. Se borra todo lo que hay en la venta.';

  @override
  String get merchant_tutorial_done_title => '¡Listo!';

  @override
  String get merchant_tutorial_done_body =>
      'Ya sabes vender en el Modo Comerciante. Al tocar Entendido, borramos los ejemplos del tutorial.';

  @override
  String get merchant_default_product_name => 'Producto 01';

  @override
  String get merchant_loose_value => 'Monto Suelto';

  @override
  String get merchant_add_item_first =>
      'Agrega ítems al carrito antes de finalizar la venta';

  @override
  String get merchant_min_sale_value =>
      'El monto mínimo para finalizar la venta es R\$ 20,00';

  @override
  String merchant_add_product_error(String error) {
    return 'Error al agregar el producto: $error';
  }

  @override
  String merchant_update_product_error(String error) {
    return 'Error al actualizar el producto: $error';
  }

  @override
  String merchant_remove_product_error(String error) {
    return 'Error al eliminar el producto: $error';
  }

  @override
  String get merchant_tab_keypad => 'Teclado';

  @override
  String get merchant_tab_items => 'Ítems';

  @override
  String get merchant_load_products_error => 'Error al cargar los productos';

  @override
  String get merchant_mode_header => 'Modo Comerciante';

  @override
  String get merchant_clear_cart => 'Vaciar';

  @override
  String get merchant_no_products_title => 'Sin productos registrados';

  @override
  String get merchant_no_products_body =>
      'Empieza agregando tu primer producto\ntocando el botón + de abajo';

  @override
  String get merchant_delete_item_title => 'Eliminar ítem';

  @override
  String merchant_delete_item_confirm(String name) {
    return '¿Eliminar \"$name\"?';
  }

  @override
  String get merchant_delete_action => 'Eliminar';

  @override
  String get merchant_add_product_title => 'Agregar Producto';

  @override
  String get merchant_edit_product_title => 'Editar Producto';

  @override
  String get merchant_product_name_label => 'Nombre del producto';

  @override
  String get merchant_product_name_hint => 'Ingresa el nombre del producto';

  @override
  String get merchant_price_label => 'Precio';

  @override
  String get merchant_add_action => 'Agregar';

  @override
  String get merchant_min_sale_short => 'Mín. R\$ 20,00';

  @override
  String merchant_max_sale_short(String amount) {
    return 'Máx. R\$ $amount';
  }

  @override
  String get merchant_finalize_sale_button => 'Finalizar Venta';

  @override
  String get merchant_charge_receive_title => 'Recibir';

  @override
  String get merchant_charge_instruction_prefix =>
      'Elige el activo que deseas recibir en ';

  @override
  String get merchant_limit_daily => 'Límite diario';

  @override
  String get merchant_limit_per_transaction => 'Por transacción';

  @override
  String get merchant_limit_min => 'Monto mínimo';

  @override
  String get merchant_limits_load_error => 'Error al cargar los límites';

  @override
  String get merchant_generate_qr => 'Generar código QR';

  @override
  String get merchant_payment_method_title => '¿Cómo pagará el cliente?';

  @override
  String get merchant_payment_method_subtitle =>
      'Elija una opción para continuar.';

  @override
  String get merchant_payment_method_qr_title => 'Código QR Pix';

  @override
  String get merchant_payment_method_qr_description =>
      'Muestre el código QR. El cliente paga en la app del banco.';

  @override
  String get merchant_payment_method_link_title => 'Enlace de pago';

  @override
  String get merchant_payment_method_link_description =>
      'Genere un enlace para que el cliente pague desde donde esté.';

  @override
  String get merchant_payment_method_tag_instant => 'Al instante';

  @override
  String get merchant_payment_method_tag_cpf => 'Pide CPF';

  @override
  String get merchant_payment_method_tag_remote => 'A distancia';

  @override
  String get merchant_payment_method_tag_browser => 'En el navegador';

  @override
  String merchant_payment_receive_in(String asset) {
    return 'Usted recibe en $asset';
  }

  @override
  String get merchant_payment_link_scan_hint =>
      'El cliente escanea el código QR con la cámara del celular y paga en el navegador.';

  @override
  String get merchant_payment_link_share => 'Compartir enlace';

  @override
  String get merchant_payment_link_share_subtitle =>
      'Envíalo al cliente por mensaje';

  @override
  String get merchant_payment_link_creating => 'Generando enlace de pago...';

  @override
  String get merchant_payment_link_open => 'Abrir en el navegador';

  @override
  String get merchant_payment_link_open_subtitle =>
      'Ve la página que abre el cliente';

  @override
  String get merchant_payment_link_open_failed =>
      'No fue posible abrir el navegador.';

  @override
  String merchant_payment_link_share_message(String amount, String url) {
    return 'Pague $amount con Pix: $url';
  }

  @override
  String get merchant_payment_link_done => 'Finalizar venta';

  @override
  String merchant_validation_min_amount(String amount) {
    return 'Monto mínimo: R\$ $amount';
  }

  @override
  String merchant_validation_max_per_tx(String amount) {
    return 'Límite por transacción: R\$ $amount';
  }

  @override
  String get merchant_exit_ready => '¿Listo para vender?';

  @override
  String get merchant_exit_new_payment => 'Recibir nuevo pago';

  @override
  String get merchant_exit_back_to_wallet => '¿Quieres acceder a la billetera?';

  @override
  String get merchant_items_section => 'Ítems';

  @override
  String merchant_qty_prefix(int qty) {
    return 'x$qty';
  }

  @override
  String get guided_tour_skip => 'Omitir';

  @override
  String guided_tour_progress(int step, int total) {
    return '$step de $total';
  }

  @override
  String get guided_tour_show_again => 'Cómo funciona';

  @override
  String get swap_tour_send_title => 'Cambia una moneda por otra';

  @override
  String get swap_tour_send_body =>
      'Elige la moneda que vas a enviar y escribe cuánto. ¿Quieres usar todo lo que tienes de esa moneda? Toca MAX.';

  @override
  String get swap_tour_reverse_title => 'Invertir';

  @override
  String get swap_tour_reverse_body =>
      'Toca esta flecha para darles la vuelta: lo que envías pasa a ser lo que recibes.';

  @override
  String get swap_tour_receive_title => 'Cuánto recibes';

  @override
  String get swap_tour_receive_body =>
      'Esto es lo que llegará a tu billetera. Cambia un poco, porque el precio de las monedas cambia todo el tiempo.';

  @override
  String swap_tour_fiat_title(String currency) {
    String _temp0 = intl.Intl.selectLogic(currency, {
      'brl': 'reales',
      'usd': 'dólares',
      'other': 'dinero',
    });
    return 'Escribir en $_temp0';
  }

  @override
  String swap_tour_fiat_body(String currency) {
    String _temp0 = intl.Intl.selectLogic(currency, {
      'brl': 'reales',
      'usd': 'dólares',
      'other': 'dinero',
    });
    return 'Activa este botón si te resulta más fácil escribir el monto en $_temp0.';
  }

  @override
  String get swap_tour_review_title => 'Revisa antes de cambiar';

  @override
  String get swap_tour_review_body =>
      'Toca Swap para ver un resumen con el monto y las tarifas. Nada sale de tu billetera hasta que confirmes.';

  @override
  String get home_tour_balance_title => 'Tu saldo';

  @override
  String get home_tour_balance_body =>
      'Este es todo lo que tienes en la billetera. Toca el ojo para ocultar el monto.';

  @override
  String get home_tour_change_title => '¿Subió o bajó?';

  @override
  String get home_tour_change_body =>
      'Aquí ves cuánto cambió tu saldo. Tócalo para ver el historial.';

  @override
  String get home_tour_history_title => 'Historial del saldo';

  @override
  String get home_tour_history_body =>
      'Este gráfico muestra cuándo tu saldo subió o bajó. Para cerrarlo, toca fuera o deslízalo hacia abajo.';

  @override
  String get home_tour_actions_title => 'Recibir y enviar';

  @override
  String get home_tour_actions_body =>
      'Toca Recibir para que alguien te mande monedas. Toca Enviar para mandar monedas a otra persona.';

  @override
  String get home_tour_assets_title => 'Tus activos';

  @override
  String get home_tour_assets_body =>
      'Aquí están las monedas de tu billetera. Toca una para ver su precio.';

  @override
  String get home_tour_market_title => 'Precio de la moneda';

  @override
  String get home_tour_market_body =>
      'Aquí ves el precio de la moneda y su gráfico. Para cerrarlo, toca fuera o deslízalo hacia abajo.';

  @override
  String get home_tour_transactions_title => 'Tus transacciones';

  @override
  String get home_tour_transactions_body =>
      'Todo lo que entra y sale de tu billetera aparece aquí abajo.';

  @override
  String get home_tour_status_title => 'Avisos';

  @override
  String get home_tour_status_body =>
      'Cuando la app se esté actualizando o no tenga internet, aparece un aviso aquí arriba.';

  @override
  String get home_tour_phrase_title => 'Guarda tu frase';

  @override
  String get home_tour_phrase_body =>
      'La frase de recuperación es la llave de tu billetera. Anótala en papel y guárdala bien. Para verla de nuevo, ve a Menú y toca Ver frase de recuperación.';

  @override
  String get merchant_total_label => 'Total de la venta';

  @override
  String get merchant_edit_action => 'Editar';

  @override
  String get merchant_clear_cart_confirm_title => '¿Vaciar el carrito?';

  @override
  String get merchant_clear_cart_confirm_body =>
      'Se quitarán los artículos de esta venta.';

  @override
  String get merchant_product_name_required =>
      'Ingresa el nombre del producto.';

  @override
  String get merchant_product_price_required =>
      'Ingresa un precio mayor que cero.';

  @override
  String get common_error => 'Error';

  @override
  String get error_open_browser_link_copied =>
      'No se pudo abrir el navegador. Enlace copiado al portapapeles.';

  @override
  String get pix_you_will_receive => 'Recibirás';

  @override
  String pix_of_amount(String amount) {
    return 'de R\$ $amount';
  }

  @override
  String get pix_fees_applied => 'Tarifas aplicadas';

  @override
  String get pix_fee_fixed_label => 'Tarifa fija';

  @override
  String get pix_fee_fixed_mooze => 'Tarifa fija (Mooze)';

  @override
  String get pix_fee_fixed_for_small_subtitle => 'Para montos hasta R\$ 55';

  @override
  String get pix_fee_mooze => 'Tarifa Mooze';

  @override
  String get pix_fee_processor => 'Tarifa de la procesadora';

  @override
  String get pix_fee_referral_discount => 'Ya con 15% de descuento aplicado';

  @override
  String pix_fee_savings(String amount) {
    return '¡Ahorraste R\$ $amount con el código de referido!';
  }

  @override
  String get pix_waiting_amount_title => 'Esperando monto';

  @override
  String get pix_waiting_amount_body =>
      'Ingresa un monto válido para ver\nel resumen de la transacción';

  @override
  String get pix_payment_screen_title => 'Pago PIX';

  @override
  String pix_qr_generation_error(String error) {
    return 'Error al generar el código QR: $error';
  }

  @override
  String get pix_payment_expired_body =>
      'El plazo para realizar el pago ha expirado. Por favor, genera un nuevo PIX.';

  @override
  String get pix_fees_screen_header_title => 'Tarifas Transparentes';

  @override
  String get pix_fees_screen_header_subtitle =>
      'Conoce nuestras tarifas de depósito vía PIX';

  @override
  String get pix_fees_screen_fixed_fee_title => 'Tarifa Fija';

  @override
  String get pix_fees_screen_fixed_fee_subtitle =>
      'Para depósitos hasta R\$ 55,00';

  @override
  String pix_fees_screen_fixed_fee_breakdown(String mooze, String processor) {
    return 'R\$ $mooze Mooze + R\$ $processor Procesadora';
  }

  @override
  String get pix_fees_screen_percentage_title => 'Tarifas Porcentuales';

  @override
  String get pix_fees_screen_percentage_subtitle =>
      'Para depósitos superiores a R\$ 55,00';

  @override
  String get pix_fees_screen_tab_no_discount => 'Sin Descuento';

  @override
  String get pix_fees_screen_tab_with_discount => 'Con Descuento';

  @override
  String pix_fees_screen_fee_range_before(String percentage) {
    return 'antes $percentage%';
  }

  @override
  String pix_fees_screen_fee_range_label(String min, String max) {
    return 'R\$ $min hasta R\$ $max';
  }

  @override
  String get pix_fees_screen_referral_title => 'Bono de Referido';

  @override
  String get pix_fees_screen_referral_subtitle => 'Usa un código de referido';

  @override
  String get pix_fees_screen_referral_discount => '15% de descuento';

  @override
  String get pix_fees_screen_referral_disclaimer =>
      'Todas las tarifas porcentuales se multiplican por 0,85';

  @override
  String get pix_fees_screen_examples_title => 'Ejemplos Prácticos';

  @override
  String get pix_fees_screen_example_deposit => 'Depósito';

  @override
  String get pix_fees_screen_example_receive => 'Recibes';

  @override
  String get pix_fees_screen_example_with_referral => 'Con referido';

  @override
  String get pix_fees_screen_example_fee_label => 'Tarifa';

  @override
  String pix_fees_screen_fee_calculation_of(String percentage, String amount) {
    return '$percentage% de R\$ $amount';
  }

  @override
  String get pix_fees_screen_footer_title => 'Información Importante';

  @override
  String get pix_fees_back_to_top => 'Volver arriba';

  @override
  String get pix_fees_screen_footer_info_1 =>
      'La tarifa fija de R\$ 2,00 aplica solo para depósitos hasta R\$ 55,00';

  @override
  String get pix_fees_screen_footer_info_2 =>
      'Para montos superiores a R\$ 55,00, se aplican las tarifas porcentuales';

  @override
  String get pix_fees_screen_footer_info_3 =>
      'El descuento del 15% con referido aplica solo a las tarifas porcentuales';

  @override
  String get pix_fees_screen_footer_info_4 =>
      'Las tarifas se deducen automáticamente del monto depositado';

  @override
  String get tx_detail_blockchain => 'Blockchain';

  @override
  String get tx_detail_fee => 'Comisión';

  @override
  String tx_detail_datetime(String date, String time) {
    return '$date a las $time';
  }

  @override
  String get tx_detail_swap_label => 'Intercambio de activos';

  @override
  String get tx_detail_sent => 'Enviado';

  @override
  String get tx_detail_received => 'Recibido';

  @override
  String get tx_detail_expected => 'Esperado';

  @override
  String get tx_step_created => 'Creada';

  @override
  String get tx_step_detected => 'Detectada';

  @override
  String get tx_step_on_network => 'En la red';

  @override
  String get tx_step_converting => 'Convirtiendo';

  @override
  String get tx_type_redeposit => 'Auto-redepósito';

  @override
  String get tx_type_unknown => 'Desconocido';

  @override
  String get tx_status_failed_processed => 'Reembolso Procesado';

  @override
  String get tx_status_refundable_pending => 'Esperando Reembolso';

  @override
  String get tx_status_confirmed_fem => 'Confirmada';

  @override
  String get tx_detail_confirmations => 'Confirmaciones';

  @override
  String tx_detail_confirmations_full(int target) {
    return '$target+ confirmaciones';
  }

  @override
  String tx_detail_confirmations_progress(int count, int target) {
    return '$count/$target confirmaciones';
  }

  @override
  String tx_detail_current_value(String value) {
    return 'Valor actual: $value';
  }

  @override
  String get tx_detail_preimage_label => 'Preimagen';

  @override
  String get tx_detail_preimage_pending =>
      'Preimagen pendiente: cuando tu transacción se confirme, la preimagen aparecerá aquí';

  @override
  String tx_detail_submarine_btc_to_lbtc(String from, String to) {
    return 'Swap de red: Enviaste $from y recibirás $to. Cuando la transacción on-chain se confirme, los fondos aparecerán automáticamente en Liquid Network.';
  }

  @override
  String tx_detail_submarine_lbtc_to_btc(String from, String to) {
    return 'Swap de red: Enviaste $from y recibirás $to. Una vez procesado, la transacción se enviará a la blockchain de Bitcoin.';
  }

  @override
  String get tx_detail_submarine_generic =>
      'Swap de red: transacción entre redes diferentes. Espera la confirmación.';

  @override
  String get tx_detail_submarine_default =>
      'Esta transacción representa un swap de red. Una vez confirmada, recibirás los fondos en la red de destino.';

  @override
  String get tx_detail_request_refund => 'Solicitar Reembolso';

  @override
  String get tx_detail_request_refund_subtitle => 'Recupera tus fondos ahora';

  @override
  String get tx_detail_view_send => 'Ver Envío';

  @override
  String get tx_detail_view_receive => 'Ver Recepción';

  @override
  String get tx_detail_view_send_tx => 'Ver transacción de envío';

  @override
  String get tx_detail_view_refund_tx => 'Ver transacción de reembolso';

  @override
  String get tx_detail_send_tx_id => 'ID TX Envío';

  @override
  String get tx_detail_refund_tx_id => 'ID TX Reembolso';

  @override
  String get tx_detail_quote_id => 'ID de la cotización de SideSwap';

  @override
  String get tx_detail_validate_payment => 'Validar Pago';

  @override
  String get tx_detail_verify_preimage => 'Verificar preimagen';

  @override
  String tx_detail_send_id_label(String chain) {
    return 'ID de Envío ($chain)';
  }

  @override
  String tx_detail_receive_id_label(String chain) {
    return 'ID de Recepción ($chain)';
  }

  @override
  String get main_settings_title => 'Menú';

  @override
  String get main_settings_section_merchant => 'COMERCIANTE';

  @override
  String get main_settings_section_transactions => 'TRANSACCIONES';

  @override
  String get main_settings_section_settings => 'CONFIGURACIÓN';

  @override
  String get main_settings_section_wallet => 'BILLETERA';

  @override
  String get main_settings_section_external_links => 'ENLACES EXTERNOS';

  @override
  String get main_settings_section_fees => 'TARIFAS';

  @override
  String get main_settings_section_version => 'VERSIÓN';

  @override
  String get main_settings_settings_label => 'Configuración';

  @override
  String get main_settings_wallet_level => 'Nivel de la billetera';

  @override
  String get main_settings_pix_fees => 'Tarifas de PIX';

  @override
  String get main_settings_btc_services => 'Servicios vía Bitcoin';

  @override
  String get main_settings_support => 'Soporte';

  @override
  String get onboarding_1_eyebrow => 'BITCOIN Y LIQUID';

  @override
  String get onboarding_1_title => 'Una billetera solo tuya';

  @override
  String get onboarding_1_highlight => 'solo tuya';

  @override
  String get onboarding_1_body =>
      'Guarda Bitcoin, L-BTC, DePix y USDt en un solo lugar. Nadie más que tú tiene acceso.';

  @override
  String get onboarding_2_eyebrow => 'PIX';

  @override
  String get onboarding_2_title => 'Pix ahora habla Bitcoin';

  @override
  String get onboarding_2_highlight => 'Bitcoin';

  @override
  String get onboarding_2_body =>
      'Compra con Pix, paga cualquier clave o código QR con tu saldo y crea enlaces de cobro.';

  @override
  String get onboarding_3_eyebrow => 'SWAP';

  @override
  String get onboarding_3_title => 'Tu dinero, en diferentes monedas';

  @override
  String get onboarding_3_highlight => 'diferentes monedas';

  @override
  String get onboarding_3_body =>
      'Intercambia entre Bitcoin, L-BTC, DePix y USDt directamente en la app, sin usar varias plataformas.';

  @override
  String get onboarding_4_eyebrow => 'SEGURIDAD';

  @override
  String get onboarding_4_title => 'Solo tú tienes la llave';

  @override
  String get onboarding_4_highlight => 'tú';

  @override
  String get onboarding_4_body =>
      'Tus palabras de recuperación quedan solo contigo. Guárdalas bien: con ellas recuperas todo en cualquier celular.';

  @override
  String get onboarding_skip => 'Omitir';

  @override
  String get first_access_create_wallet => 'Crear Billetera';

  @override
  String get first_access_import_wallet => 'Importar billetera';

  @override
  String get first_access_terms_prefix => 'He leído y acepto los ';

  @override
  String get first_access_terms_link => 'Términos y Condiciones';

  @override
  String get level_my_levels => 'Mis Niveles';

  @override
  String level_label(int n) {
    return 'Nivel $n';
  }

  @override
  String get level_current => 'Nivel actual: ';

  @override
  String level_progress(int percent) {
    return 'Progreso: $percent%';
  }

  @override
  String level_next(String name) {
    return 'Siguiente: $name';
  }

  @override
  String get level_load_error => 'Error al cargar el nivel';

  @override
  String get level_load_retry => 'Inténtalo más tarde.';

  @override
  String get level_user_label => 'Nivel de usuario';

  @override
  String get level_name_bronze => 'Bronce';

  @override
  String get level_name_silver => 'Plata';

  @override
  String get level_name_gold => 'Oro';

  @override
  String get level_name_diamond => 'Diamante';

  @override
  String get level_up_badge => '¡SUBISTE DE NIVEL!';

  @override
  String get level_up_title => '¡Subiste de nivel!';

  @override
  String get level_up_message =>
      '¡Sigue así para desbloquear aún más beneficios!';

  @override
  String get level_down_badge => 'NIVEL REDUCIDO';

  @override
  String get level_down_title => 'Tu nivel bajó';

  @override
  String get level_down_message =>
      'Esto ocurre cuando la billetera queda inactiva por un tiempo. Pero no te preocupes: puedes recuperar tu nivel usando la app.';

  @override
  String get level_down_tip =>
      'Consejo: usa la billetera con regularidad para recuperar tus beneficios y volver a subir de nivel.';

  @override
  String get level_desc_bronze =>
      'Empieza moviendo pequeños montos y desbloquea los primeros beneficios.';

  @override
  String get level_desc_silver =>
      'Cuanto más gastes, más subes de nivel. Alcanza el nivel Plata.';

  @override
  String get level_desc_gold =>
      'Nivel Gold con límites mayores para movimientos más grandes.';

  @override
  String get level_desc_max =>
      'Nivel máximo con los límites más altos y beneficios exclusivos.';

  @override
  String get wallet_levels_title => 'Niveles de la Billetera';

  @override
  String get wallet_levels_api_down_title => 'No se pudo actualizar';

  @override
  String get wallet_levels_api_down_body =>
      'Los datos pueden estar desactualizados. Algunas funciones están temporalmente no disponibles.';

  @override
  String get wallet_levels_load_error_title => 'Error al cargar los niveles';

  @override
  String get wallet_levels_load_error_body =>
      'Verifica tu conexión a internet e inténtalo de nuevo';

  @override
  String get wallet_levels_header_title => 'Crece con Mooze';

  @override
  String get wallet_levels_header_subtitle =>
      'Cuanto más mueves, más beneficios y límites desbloqueas.';

  @override
  String get wallet_levels_quick_unlock_title => 'Desbloquea';

  @override
  String get wallet_levels_quick_unlock_subtitle => 'Aumenta límites';

  @override
  String get wallet_levels_quick_earn_title => 'Gana';

  @override
  String get wallet_levels_quick_earn_subtitle => 'Beneficios extras';

  @override
  String get wallet_levels_quick_status_title => 'Estado';

  @override
  String get wallet_levels_quick_status_subtitle => 'Reconocimiento VIP';

  @override
  String get wallet_levels_current_limits_title => 'Tus Límites Actuales';

  @override
  String wallet_levels_current_level(String levelName) {
    return 'Nivel: $levelName';
  }

  @override
  String get wallet_levels_limit_per_transaction => 'Por transacción';

  @override
  String get wallet_levels_limit_daily => 'Límite diario';

  @override
  String get wallet_levels_limit_minimum => 'Mínimo';

  @override
  String get wallet_levels_next_level_hint =>
      '¡Sigue usando para desbloquear el siguiente nivel!';

  @override
  String wallet_levels_next_level_hint_named(String nextLevelName) {
    return '¡Sigue usando para desbloquear el siguiente nivel $nextLevelName!';
  }

  @override
  String get wallet_levels_load_limits_error_title =>
      'Error al cargar los límites';

  @override
  String get wallet_levels_load_limits_error_body =>
      'Inténtalo más tarde o contacta soporte.';

  @override
  String get update_available_short => 'Nueva actualización disponible';

  @override
  String get update_available_body =>
      'Actualiza para obtener mejoras y correcciones';

  @override
  String get update_available_button => 'Actualizar';

  @override
  String get update_dialog_title => 'Actualización Disponible';

  @override
  String get update_dialog_body => 'Hay una nueva versión de la aplicación.';

  @override
  String get update_current_version => 'Versión actual:';

  @override
  String get update_new_version => 'Nueva versión:';

  @override
  String get update_dialog_recommend =>
      'Recomendamos actualizar para obtener las mejoras más recientes y correcciones de errores.';

  @override
  String get update_later => 'Más tarde';

  @override
  String get info_overlay_dismiss_hint => 'Toca fuera de esta área para cerrar';

  @override
  String get auth_syncing => 'Sincronizando...';

  @override
  String get api_down_dialog_title => 'No se pudo actualizar';

  @override
  String get api_down_dialog_body =>
      'Algunas funciones están temporalmente no disponibles.';

  @override
  String get api_down_maintenance_title => 'Mientras tanto';

  @override
  String get api_down_warning_list =>
      '• PIX no disponible\n• Sincronización en pausa\n• Datos en caché en uso';

  @override
  String get api_down_dialog_footer => 'Inténtalo de nuevo en unos minutos.';

  @override
  String get api_down_indicator => 'No se pudo actualizar';

  @override
  String get sync_error_indicator => 'Error de Sync';

  @override
  String get sync_error_dialog_title => 'Error de Sincronización';

  @override
  String get sync_error_dialog_body =>
      'No se pudo actualizar. Inténtalo de nuevo.';

  @override
  String get sync_error_warning =>
      'Algunas funciones están temporalmente no disponibles.';

  @override
  String get status_banner_hint => 'Toca para ver detalles';

  @override
  String get device_integrity_title => 'Aviso de seguridad del dispositivo';

  @override
  String get device_integrity_rooted =>
      'Este dispositivo parece tener root o jailbreak.';

  @override
  String get device_integrity_emulator =>
      'La app se está ejecutando en un emulador.';

  @override
  String get device_integrity_body =>
      'En un dispositivo así, otras apps podrían leer los datos de la billetera o cambiar lo que aparece en la pantalla. Puedes seguir usando la app, pero guarda tu frase de recuperación fuera de este dispositivo y mantén aquí solo montos del día a día.';

  @override
  String get device_integrity_advisory =>
      'Esta verificación puede equivocarse y no protege la billetera.';

  @override
  String get device_integrity_pix_unavailable =>
      'Por eso, Pix no está disponible en este dispositivo.';

  @override
  String get pix_unavailable_title =>
      'Pix no está disponible en este dispositivo';

  @override
  String get pix_unavailable_body =>
      'Por seguridad, Pix no funciona en dispositivos con root o jailbreak, ni en emuladores. El resto de la billetera sigue funcionando: saldos, envíos, recepciones, swaps y conversiones.';

  @override
  String get pix_unavailable_action => 'Ir a la billetera';

  @override
  String get pix_unavailable_test_network_title =>
      'Pix no está disponible en la red de prueba';

  @override
  String get pix_unavailable_test_network_body =>
      'Esta app de prueba usa una red de prueba, con monedas sin valor, y Pix mueve dinero real. El resto de la billetera sigue funcionando: saldos, envíos, recepciones y swaps.';

  @override
  String get status_island_sync => 'Sync';

  @override
  String get status_island_sync_error => 'Error';

  @override
  String get pin_create_title => 'Crear PIN';

  @override
  String get pin_create_min_length => 'El PIN debe tener al menos 6 caracteres';

  @override
  String get pin_create_yours => 'Crea tu ';

  @override
  String get pin_create_intro_prefix => 'El ';

  @override
  String get pin_create_intro_suffix =>
      'se utilizará para autorizar transacciones y acceder a tu billetera.';

  @override
  String get pin_change_title => 'Cambiar PIN';

  @override
  String get pin_change_min_length => 'El PIN debe tener al menos 6 caracteres';

  @override
  String get pin_change_yours => 'Crea tu nuevo ';

  @override
  String get pin_change_intro_prefix => 'Tu nuevo ';

  @override
  String get pin_change_intro_suffix =>
      'se utilizará para autorizar transacciones y acceder a tu billetera.';

  @override
  String get currency_select_title => 'Seleccionar Moneda';

  @override
  String get currency_display_label => 'Moneda de visualización';

  @override
  String get currency_display_description =>
      'Elige la moneda utilizada para mostrar precios y valores en toda la aplicación.';

  @override
  String get currency_brl_name => 'Brasil (Real Brasileño)';

  @override
  String get currency_usd_name => 'Estados Unidos (Dólar)';

  @override
  String get referral_save_title => '¡Ahorra con referidos!';

  @override
  String get referral_discount_badge => 'HASTA 15% DE DESCUENTO';

  @override
  String get referral_save_description =>
      'Ingresa tu código de referido y disfruta descuentos exclusivos en todas las tarifas de la plataforma.';

  @override
  String get referral_active_title => 'Descuento Activo';

  @override
  String referral_code_with_value(String code) {
    return 'Código: $code';
  }

  @override
  String get referral_savings_message =>
      '¡Estás ahorrando en todas las transacciones!';

  @override
  String get referral_apply_code => 'Aplicar Código';

  @override
  String get referral_validating => 'Validando...';

  @override
  String get referral_api_down_warning =>
      'No es posible aplicar códigos de referido en este momento. Inténtalo de nuevo más tarde.';

  @override
  String get referral_input_unavailable => 'No disponible';

  @override
  String get referral_input_hint => 'Ej: MOOZE123';

  @override
  String get referral_input_label => 'Código de Referido';

  @override
  String get pix_fee_conversion_title => 'Tarifas de conversión';

  @override
  String get pix_fee_discount_active_short => 'Descuento activo';

  @override
  String get pix_fee_tier1_range => 'R\$ 20 a R\$ 55';

  @override
  String pix_fee_tier1_value(String amount) {
    return 'R\$ $amount fijo *';
  }

  @override
  String get pix_fee_tier2_range => 'R\$ 55 a R\$ 499';

  @override
  String pix_fee_tier2_value(String rate) {
    return '$rate%';
  }

  @override
  String get pix_fee_tier3_range => 'R\$ 500 a R\$ 3.000';

  @override
  String pix_fee_tier3_value(String rate) {
    return '$rate% *';
  }

  @override
  String get pix_fee_footnote_discount =>
      '* 15% de descuento para usuarios con código de referido.';

  @override
  String get pix_fee_footnote_network =>
      '* Tarifas de red/spread variable por cuenta del usuario.';

  @override
  String get pix_fee_discount_chip_15 => '−15%';

  @override
  String get support_user_code_load_error_inline => 'Error al cargar el código';

  @override
  String get support_user_code_unique => 'Código único';

  @override
  String get wallet_send_appbar_title => 'Enviar activos';

  @override
  String get wallet_send_instruction_prefix =>
      'Elige el activo que quieres enviar en ';

  @override
  String get wallet_send_address_label => 'Dirección de destino';

  @override
  String get wallet_send_address_hint => 'Escribe o pega la dirección';

  @override
  String get wallet_send_address_scan_qr => 'Escanear código QR';

  @override
  String get wallet_send_address_paste => 'Pegar';

  @override
  String get wallet_send_address_clear => 'Borrar';

  @override
  String get wallet_send_address_paste_empty => 'Portapapeles vacío';

  @override
  String get wallet_send_select_asset => 'Selecciona un activo';

  @override
  String get wallet_send_available_balance => 'Saldo disponible';

  @override
  String get wallet_send_balance_unavailable => 'No disponible';

  @override
  String get wallet_send_balance_load_error => 'Error al cargar';

  @override
  String get wallet_send_amount_label => 'Monto';

  @override
  String get wallet_send_amount_hint => 'Ingresa el monto';

  @override
  String get wallet_send_amount_in_sats => 'Monto en Satoshis:';

  @override
  String get wallet_send_amount_valid => '¡Monto válido!';

  @override
  String get wallet_send_conversion_asset => 'Activo';

  @override
  String get wallet_send_conversion_sats => 'Satoshis';

  @override
  String get wallet_send_conversion_fiat => 'Fiat';

  @override
  String get wallet_send_drain_title => 'Envío Total de Fondos';

  @override
  String wallet_send_drain_body(String asset) {
    return 'Seleccionaste enviar todos los fondos del activo $asset.';
  }

  @override
  String get wallet_send_drain_ready =>
      'Listo para revisar - las tarifas se descontarán del monto total';

  @override
  String get wallet_send_drain_ready_token =>
      'Listo para revisar - se enviará todo el saldo, y la tarifa de la red se paga en L-BTC';

  @override
  String get wallet_send_fee_estimated => 'Tarifa estimada';

  @override
  String wallet_send_fee_payjoin_note(String ticker) {
    return 'Sin L-BTC en la billetera: envío por PayJoin, a través de SideSwap, con la tarifa pagada en $ticker.';
  }

  @override
  String wallet_send_drain_ready_payjoin(String ticker) {
    return 'Listo para revisar - se enviará todo el saldo, menos la tarifa, que se paga en $ticker a través de SideSwap';
  }

  @override
  String get wallet_send_fee_calculating => 'Calculando tarifa...';

  @override
  String get wallet_send_fee_calc_error => 'Error al calcular la tarifa';

  @override
  String get wallet_send_fee_free => 'Gratis';

  @override
  String get wallet_send_lbtc_disclaimer_title =>
      'Cómo funciona el envío de activos';

  @override
  String get wallet_send_lbtc_disclaimer_body =>
      'En la red Liquid, la tarifa de envío se paga en L-BTC.';

  @override
  String get wallet_send_lbtc_network_fees_title => 'Sin L-BTC en la billetera';

  @override
  String get wallet_send_lbtc_network_fees_desc =>
      'Aún puedes enviar DePIX o USDT usando PayJoin, a través de SideSwap. La tarifa se cobra en el propio activo y es más cara.';

  @override
  String get wallet_send_lbtc_obtain_title => '¿Quieres pagar menos tarifa?';

  @override
  String get wallet_send_lbtc_obtain_desc_disclaimer =>
      'Usa la función SWAP para obtener L-BTC, o recibe L-BTC por la red Liquid.';

  @override
  String get wallet_send_lbtc_obtain_desc_info =>
      'Usa la función SWAP para obtener L-BTC en la propia app. Con L-BTC en la billetera, la tarifa es más baja.';

  @override
  String get wallet_send_lbtc_disclaimer_tip =>
      'Con un pequeño saldo de L-BTC, pagas la tarifa más baja al enviar DePIX o USDT.';

  @override
  String wallet_send_lbtc_disclaimer_understood_countdown(int seconds) {
    return 'Entendido ($seconds)';
  }

  @override
  String get wallet_send_lbtc_info_title => 'Información sobre tarifas';

  @override
  String get wallet_send_lbtc_info_step1_title => 'L-BTC para tarifas de red';

  @override
  String get wallet_send_lbtc_info_step1_desc =>
      'La red Liquid cobra la tarifa en L-BTC (Liquid Bitcoin). Sin L-BTC en la billetera, aún puedes enviar DePIX o USDT usando PayJoin, a través de SideSwap: la tarifa se cobra en el propio activo y es más cara.';

  @override
  String get wallet_send_lbtc_info_step3_title => 'Recibe por Liquid';

  @override
  String get wallet_send_lbtc_info_step3_desc =>
      'Recibe L-BTC directamente por la red Liquid, sin usar SWAP.';

  @override
  String get wallet_send_lbtc_go_swap => 'Ir a SWAP';

  @override
  String get wallet_send_custom_fee_info_title =>
      'Tarifa personalizada en Bitcoin';

  @override
  String get wallet_send_custom_fee_info_off_desc =>
      'En envíos de Bitcoin on-chain, puedes definir la tarifa en sat/vB en lugar de elegir una velocidad. Actívala en la configuración de tarifas.';

  @override
  String get wallet_send_custom_fee_info_on_desc =>
      'En envíos de Bitcoin on-chain, toca Personalizada, debajo de las velocidades, para definir la tarifa en sat/vB.';

  @override
  String get wallet_send_custom_fee_turn_on => 'Activar tarifa personalizada';

  @override
  String get wallet_send_custom_fee_configure =>
      'Configurar tarifa personalizada';

  @override
  String get wallet_send_lbtc_insufficient_title => 'L-BTC insuficiente';

  @override
  String wallet_send_lbtc_insufficient_body(String asset) {
    return 'Necesitas L-BTC para pagar las tarifas de los mineros al enviar $asset:';
  }

  @override
  String get wallet_send_lbtc_insufficient_swap_prefix => 'Usa la función ';

  @override
  String get wallet_send_lbtc_insufficient_swap_suffix => ' para obtener L-BTC';

  @override
  String get wallet_send_lbtc_insufficient_receive =>
      'Recibe L-BTC directamente por la red Liquid';

  @override
  String get wallet_send_lbtc_banner_title => 'Sin L-BTC en la billetera';

  @override
  String get wallet_send_lbtc_banner_body =>
      'Aún puedes enviar DePIX o USDT usando PayJoin, a través de SideSwap, pero la tarifa es más cara. Para pagar menos, obtén L-BTC en SWAP.';

  @override
  String get wallet_send_lbtc_banner_action => 'Obtener vía SWAP';

  @override
  String get wallet_send_network_unidentified => 'Red no identificada';

  @override
  String get wallet_send_network_bitcoin => 'Bitcoin On-chain';

  @override
  String get wallet_send_network_liquid => 'Liquid Network';

  @override
  String get wallet_send_network_unknown => 'Red desconocida';

  @override
  String get wallet_send_predefined_label => 'Monto predefinido';

  @override
  String get wallet_send_predefined_body =>
      'Esta factura/dirección tiene un monto predefinido. El campo de cantidad se completó automáticamente.';

  @override
  String wallet_send_predefined_label_value(String label) {
    return 'Etiqueta: $label';
  }

  @override
  String wallet_send_predefined_message_value(String message) {
    return 'Mensaje: $message';
  }

  @override
  String get wallet_send_review_preparing => 'Preparando...';

  @override
  String get wallet_send_review_drain => 'Revisar Envío Total';

  @override
  String get wallet_send_review_transaction => 'Revisar Transacción';

  @override
  String wallet_send_review_lbtc_insufficient_error(String asset) {
    return 'Saldo de L-BTC insuficiente para tarifas.\n\nPara enviar $asset, necesitas L-BTC para pagar a los mineros de la red. Usa la función SWAP o recibe L-BTC por la red Liquid.';
  }

  @override
  String get wallet_send_review_insufficient_error =>
      'Saldo insuficiente para realizar el envío.\n\nAsegúrate de tener saldo suficiente para cubrir el monto y las tarifas de la red.';

  @override
  String get wallet_send_review_prepare_error =>
      'No se pudo preparar la transacción. Inténtalo de nuevo.';

  @override
  String get wallet_send_loading_conversions => 'Cargando conversiones...';

  @override
  String get wallet_send_equivalent_conversions => 'Conversiones equivalentes:';

  @override
  String get wallet_send_satoshis_label => 'Satoshis:';

  @override
  String get wallet_send_validation_attention => 'Atención';

  @override
  String get wallet_send_validation_help =>
      'Las validaciones se verifican automáticamente mientras escribes.';

  @override
  String get wallet_send_error_address_required =>
      'La dirección es obligatoria';

  @override
  String get wallet_send_error_address_invalid =>
      'Dirección inválida o no admitida';

  @override
  String wallet_send_error_asset_liquid_only(String asset) {
    return '$asset solo puede enviarse por la red Liquid';
  }

  @override
  String get wallet_send_error_liquid_only =>
      'Para enviar activos Liquid usa L-BTC, Depix o USDT';

  @override
  String get wallet_send_error_amount_positive =>
      'El monto debe ser mayor a cero';

  @override
  String get wallet_send_error_balance_check =>
      'Error al verificar el saldo disponible';

  @override
  String get wallet_send_error_insufficient_balance => 'Saldo insuficiente';

  @override
  String get wallet_send_error_address_unrecognized =>
      'Dirección inválida o no reconocida';

  @override
  String get wallet_send_error_self_transfer =>
      'No puedes enviar a tu propia dirección';

  @override
  String get wallet_send_error_pending_payments =>
      'No es posible enviar el saldo total mientras haya pagos pendientes. Espera a que se completen los pagos e inténtalo de nuevo.';

  @override
  String get wallet_send_error_validation_failed =>
      'No se pudo validar la transacción. Inténtalo de nuevo.';

  @override
  String get wallet_send_error_amount_exceeds_balance =>
      'El monto ingresado es mayor que el saldo disponible';

  @override
  String wallet_send_error_insufficient_with_fees(
    String total,
    String amount,
    String fee,
    String satText,
    String balance,
  ) {
    return 'Saldo insuficiente. Necesitas $total sats ($amount + $fee $satText de tarifa), pero solo tienes $balance sats disponibles';
  }

  @override
  String wallet_send_error_insufficient_lbtc_fee(String asset) {
    return 'Saldo de L-BTC insuficiente para la tarifa de la red. La tarifa para enviar $asset se paga en L-BTC.';
  }

  @override
  String get wallet_send_error_fee_calc_failed =>
      'No se pudieron calcular las tarifas. Inténtalo de nuevo.';

  @override
  String get wallet_send_error_validate_balance_fees =>
      'No se pudieron validar el saldo y las tarifas. Inténtalo de nuevo.';

  @override
  String get wallet_send_error_min_usdt => 'Monto mínimo para USDT es 0.5 USDT';

  @override
  String get wallet_send_error_min_depix =>
      'Monto mínimo para Depix es 1.0 Depix';

  @override
  String wallet_send_error_below_dust_limit(String minimum) {
    return 'El monto mínimo para esta dirección es $minimum sats. La red Bitcoin rechaza envíos menores.';
  }

  @override
  String get wallet_send_error_validate_limits =>
      'No se pudieron validar los límites de envío. Inténtalo de nuevo.';

  @override
  String get wallet_action_receive => 'RECIBIR';

  @override
  String get wallet_action_send => 'ENVIAR';

  @override
  String get wallet_action_buy => 'PIX';

  @override
  String get wallet_assets_section_title => 'Activos';

  @override
  String get wallet_transactions_section_title => 'Transacciones';

  @override
  String get wallet_section_see_more => 'Ver más';

  @override
  String get wallet_holding_allocation_title => 'Distribución';

  @override
  String get wallet_tx_date_today => 'Hoy';

  @override
  String get wallet_tx_date_yesterday => 'Ayer';

  @override
  String get wallet_action_more => 'Más';

  @override
  String get wallet_more_sheet_title => 'Más acciones';

  @override
  String get wallet_more_buy_pix => 'Comprar con PIX';

  @override
  String get wallet_balance_show => 'Mostrar saldo';

  @override
  String get wallet_balance_hide => 'Ocultar saldo';

  @override
  String get wallet_balance_hidden => 'Saldo oculto';

  @override
  String get wallet_balance_change_unit_hint => 'Cambiar unidad';

  @override
  String wallet_balance_partial(String assets) {
    return 'Sin $assets: precio no disponible';
  }

  @override
  String wallet_balance_updated_minutes(int minutes) {
    return 'Actualizado hace $minutes min';
  }

  @override
  String wallet_balance_updated_hours(int hours) {
    return 'Actualizado hace $hours h';
  }

  @override
  String get wallet_amount_hidden => 'Monto oculto';

  @override
  String wallet_tx_sent(String ticker) {
    return 'Enviaste $ticker';
  }

  @override
  String wallet_tx_received(String ticker) {
    return 'Recibiste $ticker';
  }

  @override
  String wallet_tx_swap_pair(String from, String to) {
    return 'Swap: $from a $to';
  }

  @override
  String wallet_tx_redeposit(String ticker) {
    return 'Autodepositaste $ticker';
  }

  @override
  String get wallet_tx_unknown => 'Tipo de transacción desconocido';

  @override
  String get wallet_tx_load_error_title =>
      'No se pudieron cargar las transacciones';

  @override
  String get wallet_tx_load_error_retry => 'Inténtalo de nuevo más tarde';

  @override
  String get wallet_tx_empty_title => 'No se encontraron transacciones';

  @override
  String get wallet_tx_empty_body =>
      'Tu historial de transacciones aparecerá aquí en cuanto realices algún movimiento.';

  @override
  String get wallet_all_assets_title => 'Todos los Activos';

  @override
  String get wallet_all_assets_subtitle =>
      'Consulta las cotizaciones de todos los activos disponibles';

  @override
  String get wallet_all_assets_favorite_hint =>
      'Toca el ícono para marcar como favorito — ';

  @override
  String wallet_all_assets_favorite_count(int count) {
    return '$count/2 seleccionados';
  }

  @override
  String get wallet_all_assets_pinned => 'En tu inicio';

  @override
  String get wallet_all_assets_others => 'Más activos';

  @override
  String get wallet_all_assets_pin_hint =>
      'Marca hasta 2 activos con la estrella para verlos en tu pantalla de inicio.';

  @override
  String get wallet_all_assets_pin => 'Mostrar en inicio';

  @override
  String get wallet_all_assets_unpin => 'Quitar de inicio';

  @override
  String get wallet_all_assets_hint_one =>
      'La pantalla de inicio muestra 1 o 2 activos. Marca otro con la estrella para ver ambos.';

  @override
  String get wallet_all_assets_hint_two =>
      'Arrastra el asa para elegir cuál aparece primero en la pantalla de inicio.';

  @override
  String get wallet_all_assets_reorder => 'Arrastrar para reordenar';

  @override
  String get wallet_all_assets_keep_one =>
      'La pantalla de inicio muestra al menos 1 activo';

  @override
  String get wallet_asset_chart_load_error => 'No se pudo cargar el gráfico';

  @override
  String get wallet_asset_stats_high => 'Máximo';

  @override
  String get wallet_asset_stats_low => 'Mínimo';

  @override
  String get wallet_portfolio_history_title => 'Historial de la cartera';

  @override
  String get wallet_portfolio_history_note =>
      'El valor de tus activos actuales a lo largo del período, a los precios de cada momento.';

  @override
  String get wallet_asset_stats_open => 'Apertura';

  @override
  String get wallet_asset_offline => 'Datos sin conexión';

  @override
  String get offline_price_title => 'App sin conexión';

  @override
  String get offline_price_saved => 'Precios guardados';

  @override
  String get offline_price_empty => 'No hay precios guardados';

  @override
  String get offline_price_load_error =>
      'No se pudieron cargar los precios guardados';

  @override
  String get offline_price_no_cache => 'Sin guardar';

  @override
  String get offline_price_age_unknown => 'Sin datos';

  @override
  String get offline_price_fresh => 'Reciente';

  @override
  String get offline_price_old => 'Antiguo';

  @override
  String get offline_price_very_old => 'Muy antiguo';

  @override
  String get offline_price_hint =>
      'Los precios se actualizarán automáticamente cuando vuelva la conexión';

  @override
  String get wallet_asset_period_day => '24 horas';

  @override
  String get wallet_asset_period_week => '7 días';

  @override
  String get wallet_asset_period_month => '30 días';

  @override
  String wallet_asset_chart_semantics(
    String asset,
    String period,
    String from,
    String to,
    String change,
  ) {
    return 'Precio de $asset en $period: de $from a $to, $change';
  }

  @override
  String get wallet_asset_chart_range_hint =>
      'Mantén pulsado para medir un intervalo';

  @override
  String get wallet_asset_range_start => 'Inicio';

  @override
  String get wallet_asset_range_end => 'Fin';

  @override
  String get wallet_asset_range_clear => 'Borrar intervalo';

  @override
  String wallet_asset_range_hours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count horas',
      one: '1 hora',
    );
    return '$_temp0';
  }

  @override
  String wallet_asset_range_days(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count días',
      one: '1 día',
    );
    return '$_temp0';
  }

  @override
  String wallet_asset_range_days_hours(int days, int hours) {
    return '$days d $hours h';
  }

  @override
  String get wallet_holding_appbar_title => 'Activos';

  @override
  String get wallet_holding_action_send => 'Enviar';

  @override
  String get wallet_holding_action_receive => 'Recibir';

  @override
  String get wallet_holding_action_swap => 'Swap';

  @override
  String get wallet_holding_empty => 'No se encontraron activos';

  @override
  String get wallet_holding_no_balance => 'Sin saldo';

  @override
  String get wallet_holding_load_error_title => 'Error al cargar activos';

  @override
  String get wallet_holding_pending_payments_title => 'Pagos en análisis';

  @override
  String wallet_holding_pending_payments_total(String currency, String value) {
    return 'Total: $currency $value';
  }

  @override
  String get wallet_holding_calculating => 'Calculando...';

  @override
  String get pix_receive_appbar_title => 'Recibir PIX';

  @override
  String get pix_receive_api_unavailable =>
      'No es posible procesar transacciones PIX en este momento. Por favor, inténtalo de nuevo más tarde.';

  @override
  String get pix_receive_info_title => 'Información sobre PIX';

  @override
  String get pix_receive_info_step1_title => 'Plazo de procesamiento';

  @override
  String get pix_receive_info_step1_desc =>
      'Los pagos vía PIX pueden procesarse en hasta 72 horas hábiles después de la confirmación.';

  @override
  String get pix_receive_info_step2_title => 'Variación de cambio (L-BTC)';

  @override
  String get pix_receive_info_step2_desc =>
      'Al elegir recibir en L-BTC, el valor final puede variar debido a la cotización del momento de la conversión. Puedes recibir más o menos que lo calculado.';

  @override
  String get pix_receive_info_step3_title => 'Sobre las tarifas';

  @override
  String get pix_receive_info_step3_desc =>
      'Las tarifas varían según el valor de la transacción. Los valores menores tienen tarifas fijas, los mayores tienen tarifas porcentuales decrecientes.';

  @override
  String get pix_receive_info_see_fees => 'Ver detalles de las tarifas';

  @override
  String get pix_receive_instruction_prefix =>
      'Elige el activo que deseas recibir en ';

  @override
  String get pix_receive_tip_more_payments =>
      'Haz más pagos para desbloquear nuevos límites';

  @override
  String get pix_receive_advance => 'Continuar';

  @override
  String get pix_receive_my_level => 'Mi Nivel';

  @override
  String get pix_receive_you_add => 'Añades';

  @override
  String get pix_receive_my_limits => 'Mis límites';

  @override
  String get pix_receive_see_levels => 'Ver niveles';

  @override
  String get pix_receive_daily_limit => 'Límite diario';

  @override
  String get pix_receive_per_transaction => 'Por transacción';

  @override
  String get pix_receive_min => 'Mín.';

  @override
  String get pix_receive_limits_error => 'Error al cargar los límites';

  @override
  String pix_receive_details(String detail) {
    return 'Detalles: $detail';
  }

  @override
  String get pix_receive_validation_invalid_amount => 'Ingresa un monto válido';

  @override
  String pix_receive_validation_below_min(String amount) {
    return 'Monto mínimo: R\$ $amount';
  }

  @override
  String pix_receive_validation_above_transaction(String amount) {
    return 'Límite por transacción: R\$ $amount';
  }

  @override
  String get pix_tip_consecutive_daily =>
      'Máx. 3 PIX seguidos del mismo titular en 30 min · Límite de R\$ 5.000/día por titular.';

  @override
  String get pix_tip_outside_rules_returned =>
      'Los pagos fuera de las reglas son devueltos automáticamente al remitente.';

  @override
  String get pix_tip_processing_avg_time =>
      'Procesamiento en 5–25 min. PIX con señales de riesgo bancario puede tardar 3–7 días (reembolsable).';

  @override
  String get pix_payment_appbar_title => 'Pago PIX';

  @override
  String get pix_payment_qr_error =>
      'No se pudo cargar el código QR. Inténtalo de nuevo.';

  @override
  String get pix_payment_time_expired_body =>
      'El plazo para realizar el pago ha expirado. Por favor, genera un nuevo PIX.';

  @override
  String get tx_filter_pix_title => 'Filtros PIX';

  @override
  String get tx_filter_deposit_status => 'Estado del depósito';

  @override
  String get tx_filter_most_recent => 'Más Reciente';

  @override
  String get tx_filter_oldest => 'Más Antiguo';

  @override
  String get tx_filter_select_period => 'Seleccionar Período';

  @override
  String get tx_filter_select => 'Selecciona';

  @override
  String get tx_filter_to => 'a';

  @override
  String get tx_filter_start_after_end_error =>
      'La fecha de inicio no puede ser posterior a la fecha de fin.';

  @override
  String get tx_history_refresh_debug => 'Actualizar (Debug)';

  @override
  String tx_history_filters_active(String description) {
    return 'Filtros activos - $description';
  }

  @override
  String get tx_history_clear => 'Limpiar';

  @override
  String tx_history_filter_count(int filtered, int total, String description) {
    return '$filtered de $total transacciones - $description';
  }

  @override
  String get tx_history_filter_refunds => 'Reembolsos';

  @override
  String tx_history_filter_from(String date) {
    return 'Desde $date';
  }

  @override
  String tx_history_filter_until(String date) {
    return 'Hasta $date';
  }

  @override
  String get tx_history_filter_oldest_first => 'Más antiguos primero';

  @override
  String get tx_history_filter_default => 'Todos';

  @override
  String get pix_filter_status_pending => 'Pago Pendiente';

  @override
  String get pix_filter_status_processing => 'Procesando 1/2';

  @override
  String get pix_filter_status_finished => 'Enviado';

  @override
  String get pix_filter_status_expired => 'Expirado';

  @override
  String get address_explorer_title => 'Direcciones y UTXOs';

  @override
  String get address_explorer_search_hint => 'Buscar dirección…';

  @override
  String address_explorer_search_match_at_index(String chain, int index) {
    return '$chain · índice $index';
  }

  @override
  String get address_explorer_search_no_match =>
      'La dirección no pertenece a su billetera.';

  @override
  String get address_explorer_tab_onchain => 'On-chain';

  @override
  String get address_explorer_tab_liquid => 'Liquid';

  @override
  String address_explorer_load_more(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Cargar $count direcciones más',
      one: 'Cargar 1 dirección más',
    );
    return '$_temp0';
  }

  @override
  String get address_explorer_loading => 'Cargando direcciones…';

  @override
  String get address_explorer_empty => 'No se encontraron direcciones.';

  @override
  String address_explorer_load_error(String error) {
    return 'Error al cargar direcciones: $error';
  }

  @override
  String get address_explorer_address_copied => 'Dirección copiada';

  @override
  String get address_explorer_status_used => 'USADA';

  @override
  String get address_explorer_status_unused => 'NO USADA';

  @override
  String address_explorer_utxo_count(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count UTXOs',
      one: '1 UTXO',
      zero: 'sin UTXOs',
    );
    return '$_temp0';
  }

  @override
  String get address_explorer_utxos_section => 'UTXOs';

  @override
  String get address_explorer_utxos_tap_to_expand => 'tocar para expandir';

  @override
  String get address_explorer_utxos_tap_to_collapse => 'tocar para contraer';

  @override
  String address_explorer_summary(int total, int used, int utxos) {
    return '$total direcciones · $used usadas · $utxos UTXOs';
  }

  @override
  String address_explorer_summary_addresses(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count direcciones',
      one: '1 dirección',
    );
    return '$_temp0';
  }

  @override
  String address_explorer_summary_status(int used, int unused) {
    return '$used usadas • $unused no usadas';
  }

  @override
  String address_explorer_summary_utxos_total(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count UTXOs',
      one: '1 UTXO',
      zero: 'sin UTXOs',
    );
    return '$_temp0';
  }

  @override
  String address_explorer_total_received(String amount) {
    return 'Recibido: $amount';
  }

  @override
  String get address_explorer_kind_receive => 'Recepción';

  @override
  String get address_explorer_kind_change => 'Cambio';

  @override
  String get address_explorer_filter_all => 'Todas';

  @override
  String get address_explorer_filter_used => 'Usadas';

  @override
  String get address_explorer_filter_unused => 'No usadas';

  @override
  String get address_explorer_filter_with_utxos => 'Con UTXOs';

  @override
  String get address_explorer_filter_empty =>
      'Ninguna dirección coincide con el filtro actual.';

  @override
  String get address_explorer_full_address_title => 'Dirección';

  @override
  String get address_explorer_full_address_copy => 'Copiar dirección';

  @override
  String get address_explorer_close => 'Cerrar';

  @override
  String get address_ownership_title => 'Verificar dirección';

  @override
  String get address_ownership_description =>
      'Pegue una dirección para verificar la propiedad';

  @override
  String get address_ownership_subtitle => 'Compatible con Bitcoin y Liquid';

  @override
  String get address_ownership_input_hint => 'bc1q… / lq1… / 1A1z…';

  @override
  String get address_ownership_paste_tooltip => 'Pegar';

  @override
  String get address_ownership_clear_tooltip => 'Limpiar';

  @override
  String get address_ownership_verify => 'Verificar';

  @override
  String get address_ownership_verifying => 'Verificando…';

  @override
  String get address_ownership_clear => 'Limpiar';

  @override
  String get address_ownership_paste_feedback => 'Pegado desde el portapapeles';

  @override
  String get address_ownership_clear_feedback => 'Limpiado';

  @override
  String address_ownership_detected(String chain) {
    return 'Detectado: $chain';
  }

  @override
  String get address_ownership_invalid_format =>
      'Formato de dirección no válido';

  @override
  String get address_ownership_owned_title => 'Tu dirección';

  @override
  String get address_ownership_not_owned_title => 'No es tu dirección';

  @override
  String get address_ownership_field_type => 'Tipo';

  @override
  String get address_ownership_field_utxos => 'UTXOs';

  @override
  String get address_ownership_field_used => 'Usada';

  @override
  String get address_ownership_field_balance => 'Saldo';

  @override
  String get address_ownership_yes => 'Sí';

  @override
  String get address_ownership_no => 'No';

  @override
  String get address_ownership_chain_bitcoin => 'Bitcoin';

  @override
  String get address_ownership_chain_liquid => 'Liquid';

  @override
  String address_ownership_index_label(int index) {
    return 'índice $index';
  }

  @override
  String get address_ownership_status_used => 'usada';

  @override
  String get address_ownership_status_unused => 'no usada';

  @override
  String get settings_section_addresses => 'DIRECCIONES';

  @override
  String get settings_verify_address => 'Verificar dirección';

  @override
  String get settings_address_explorer => 'Direcciones y UTXOs';

  @override
  String get converting_details_title => 'Conversión en progreso';

  @override
  String get converting_details_refund_title => 'El swap no se pudo completar';

  @override
  String get converting_details_refund_message =>
      'Boltz marcó este swap como reembolsable. Tus fondos están seguros — recupéralos en tu billetera usando el flujo de reembolso a continuación.';

  @override
  String get converting_details_refund_button => 'Obtener reembolso';

  @override
  String get converting_details_completed_title => 'Conversión completada';

  @override
  String get converting_details_completed_message =>
      'Los fondos han llegado a la red de destino. El swap completo ya aparece en tu historial de transacciones.';

  @override
  String get converting_details_back_to_home => 'Volver al inicio';

  @override
  String converting_details_converting_label(String from, String to) {
    return 'Convirtiendo $from → $to';
  }

  @override
  String get converting_details_peg_in => 'Peg-in';

  @override
  String get converting_details_peg_out => 'Peg-out';

  @override
  String get converting_details_you_sent => 'Enviaste';

  @override
  String get converting_details_youll_receive => 'Recibirás';

  @override
  String get converting_details_phase_preparing => 'Preparando';

  @override
  String get converting_details_phase_broadcasting => 'Transmitiendo';

  @override
  String get converting_details_phase_awaiting_confirmations =>
      'Esperando confirmaciones';

  @override
  String get converting_details_phase_failed => 'Falló';

  @override
  String get converting_details_phase_refundable => 'Reembolsable';

  @override
  String get converting_details_phase_unknown => 'Verificando el depósito';

  @override
  String get converting_details_direction => 'Dirección';

  @override
  String get converting_details_direction_peg_in =>
      'Peg-in (BTC on-chain → L-BTC)';

  @override
  String get converting_details_direction_peg_out =>
      'Peg-out (L-BTC → BTC on-chain)';

  @override
  String get converting_details_sent => 'Enviado';

  @override
  String get converting_details_estimated_receive => 'Recepción estimada';

  @override
  String get converting_details_started => 'Iniciado';

  @override
  String get converting_details_destination_address => 'Dirección de destino';

  @override
  String get converting_details_swap_id => 'ID del swap';

  @override
  String get converting_details_bitcoin_send_tx =>
      'Transacción de envío Bitcoin';

  @override
  String get converting_details_liquid_send_tx => 'Transacción de envío Liquid';

  @override
  String get converting_details_local_id => 'ID local';

  @override
  String get converting_details_help_footer =>
      'Los chain swaps mueven fondos entre Bitcoin y Liquid Bitcoin (L-BTC) y normalmente se liquidan en 30 a 60 minutos después de que se confirme la transacción de bloqueo. Tus fondos no están perdidos — están bloqueados temporalmente en el contrato del swap mientras la red de destino se pone al día.';

  @override
  String get converting_details_explanation_preparing =>
      'Construyendo la transacción de bloqueo y reservando el swap con el servicio de chain-swap.';

  @override
  String get converting_details_explanation_broadcasting_bitcoin =>
      'Firmando y transmitiendo la transacción de bloqueo a la red Bitcoin.';

  @override
  String get converting_details_explanation_broadcasting_liquid =>
      'Firmando y transmitiendo la transacción de bloqueo a la red Liquid.';

  @override
  String get converting_details_explanation_broadcasted_peg_in =>
      'Tu bloqueo de Bitcoin ha sido transmitido. Una vez que se confirme, el servicio de chain-swap lo reclamará y enviará L-BTC a tu billetera.';

  @override
  String get converting_details_explanation_broadcasted_peg_out =>
      'Tu L-BTC ha sido enviado al servicio de chain-swap. Una vez procesado, recibirás BTC en la red Bitcoin.';

  @override
  String get converting_details_explanation_failed =>
      'El swap no se pudo completar. Cualquier fondo reservado para el swap será reembolsado automáticamente.';

  @override
  String get converting_details_explanation_refundable =>
      'Boltz marcó el swap como reembolsable. Toca \"Obtener reembolso\" para enviar los fondos bloqueados de vuelta a tu billetera.';

  @override
  String get converting_details_explanation_unknown =>
      'No recibimos la confirmación del depósito. Puede que ya esté en la red: no hagas otra conversión. Seguimos verificando y actualizaremos esta pantalla.';

  @override
  String get converting_details_phase_needs_attention => 'No completada';

  @override
  String get converting_details_attention_title =>
      'Esta conversión necesita tu atención';

  @override
  String get converting_details_attention_below_minimum_peg_in =>
      'El depósito llegó a SideSwap por debajo de su mínimo, por eso no se hizo la conversión. Tus fondos no están perdidos: el soporte de SideSwap puede ayudarte a recuperarlos. Contáctalo e indica el ID de la orden.';

  @override
  String get converting_details_attention_below_minimum_peg_out =>
      'El depósito llegó a SideSwap por debajo de su mínimo. SideSwap devuelve el L-BTC a tu billetera, menos la comisión de red. Si no llega, habla con su soporte e indica el ID de la orden.';

  @override
  String get converting_details_attention_failed =>
      'SideSwap no completó esta conversión. Habla con su soporte e indica el ID de la orden.';

  @override
  String get converting_details_order_id => 'ID de la orden de SideSwap';

  @override
  String get converting_details_dismiss => 'Quitar de la lista';

  @override
  String get pending_swap_refund_available => 'Reembolso de swap disponible';

  @override
  String get pending_swap_status_preparing => 'Preparando swap…';

  @override
  String get pending_swap_status_broadcasting => 'Transmitiendo a la red…';

  @override
  String get pending_swap_status_broadcasted =>
      'Transmitido — esperando confirmaciones';

  @override
  String get pending_swap_status_failed => 'Swap fallido';

  @override
  String get pending_swap_status_refundable =>
      'Toca para reclamar tu reembolso';

  @override
  String get pending_swap_status_unknown => 'Verificando si el depósito salió…';

  @override
  String get pending_swap_needs_attention_title => 'Conversión no completada';

  @override
  String get pending_swap_status_below_minimum =>
      'Depósito por debajo del mínimo de SideSwap';

  @override
  String pending_swap_status_peg_detected(int confirmations, int required) {
    return 'Depósito visto: $confirmations de $required confirmaciones';
  }

  @override
  String get pending_swap_status_peg_processing =>
      'SideSwap está enviando la conversión';

  @override
  String pending_swap_refundable_amount(String amount) {
    return 'Reembolsable: $amount';
  }

  @override
  String get pix_first_time_title => 'Atención sobre pagos PIX';

  @override
  String get pix_first_time_description =>
      'Todos los pagos PIX pasan por un análisis de seguridad y pueden ser:';

  @override
  String get pix_first_time_item_completed => 'Efectuados en hasta 72 horas';

  @override
  String get pix_first_time_item_refunded => 'Reembolsados al pagador';

  @override
  String get pix_first_time_security_note =>
      'Este análisis es necesario para garantizar la seguridad de todos los usuarios.';

  @override
  String get pix_first_time_accept_button => 'Entiendo y acepto';

  @override
  String pix_first_time_accept_button_counting(int seconds) {
    return 'Entiendo y acepto ($seconds)';
  }

  @override
  String get swap_btc_lbtc_warning_title => 'Atención: Swap entre redes';

  @override
  String get swap_btc_lbtc_warning_intro =>
      'Información importante sobre el swap de BTC a L-BTC:';

  @override
  String get swap_btc_lbtc_warning_provider =>
      'La conversión la hace SideSwap, entre la red Bitcoin y la red Liquid.';

  @override
  String get swap_btc_lbtc_warning_timing =>
      'Normalmente tarda de 20 minutos a algunas horas. Los montos altos pueden tardar hasta unas 17 horas.';

  @override
  String get swap_btc_lbtc_warning_fee =>
      'SideSwap cobra un 0,1%, más la tarifa de la red.';

  @override
  String get swap_btc_lbtc_warning_peg_out_return =>
      'Si un envío de L-BTC queda por debajo del mínimo, SideSwap devuelve el valor a tu billetera, menos la tarifa de la red.';

  @override
  String get swap_btc_lbtc_warning_funds_safe =>
      'Tus fondos siempre están seguros, incluso en caso de reembolso.';

  @override
  String get swap_btc_lbtc_warning_accept_button => 'Entiendo y acepto';

  @override
  String swap_btc_lbtc_warning_accept_button_counting(int seconds) {
    return 'Entiendo y acepto ($seconds)';
  }

  @override
  String asset_activity_market_price(String ticker) {
    return 'Precio de $ticker';
  }

  @override
  String get asset_activity_summary_title => 'Resumen';

  @override
  String get asset_activity_received_total => 'Total recibido';

  @override
  String get asset_activity_sent_total => 'Total enviado';

  @override
  String get asset_activity_current_balance => 'Saldo actual';

  @override
  String get asset_activity_transactions => 'Transacciones';

  @override
  String get asset_activity_section_title => 'Movimientos';

  @override
  String get asset_activity_first => 'Primera actividad';

  @override
  String get asset_activity_last => 'Última actividad';

  @override
  String get asset_activity_highlights_title => 'Destacados';

  @override
  String get asset_activity_largest_receive => 'Mayor recibo';

  @override
  String get asset_activity_largest_send => 'Mayor envío';

  @override
  String get asset_activity_total_volume => 'Volumen total';

  @override
  String get asset_activity_history_title => 'Transacciones';

  @override
  String get analytics_opt_in => 'Compartir datos de uso (opcional)';

  @override
  String get analytics_description =>
      'Ayuda a mejorar Mooze enviando a PostHog pantallas visitadas y resultados de acciones, con un identificador aleatorio e información básica de la aplicación y el dispositivo. No enviamos tu frase, PIN, direcciones, saldos ni importes. Sin grabación de pantalla. Puedes desactivarlo en Ajustes en cualquier momento.';

  @override
  String get analytics_save_error =>
      'No se pudo actualizar la preferencia de datos de uso. Inténtalo de nuevo.';

  @override
  String get pix_hub_title => 'Área Pix';

  @override
  String get pix_hub_demo_badge => 'Demostración';

  @override
  String get pix_hub_demo_badge_semantics => 'Contenido de demostración';

  @override
  String get pix_hub_demo_notice_title => 'Modo demostración';

  @override
  String get pix_hub_demo_notice_body =>
      'Enviar, recibir, claves, enlaces e historial usan datos ficticios. Ningún valor sale de su cuenta. Solo el depósito en la billetera usa el servicio real de Mooze.';

  @override
  String get pix_hub_shortcut_send => 'Enviar';

  @override
  String get pix_hub_shortcut_receive => 'Recibir';

  @override
  String get pix_hub_shortcut_deposit => 'Depositar';

  @override
  String get pix_hub_more_operations => 'Más operaciones';

  @override
  String get pix_hub_action_pay_key => 'Pagar con clave Pix';

  @override
  String get pix_hub_action_pay_key_subtitle =>
      'Informe CPF, CNPJ, celular, correo o clave aleatoria.';

  @override
  String get pix_hub_action_pay_qr => 'Pagar con código QR';

  @override
  String get pix_hub_action_pay_qr_subtitle =>
      'Use la cámara para leer el código.';

  @override
  String get pix_hub_action_copy_paste => 'Pix Copiar y Pegar';

  @override
  String get pix_hub_action_copy_paste_subtitle => 'Pegue el código del cobro.';

  @override
  String get pix_hub_action_links => 'Enlaces de pago';

  @override
  String get pix_hub_action_links_subtitle => 'Cree y comparta cobros.';

  @override
  String get pix_hub_action_keys => 'Mis claves Pix';

  @override
  String get pix_hub_action_keys_subtitle =>
      'Vea, copie y comparta sus claves.';

  @override
  String get pix_hub_action_history => 'Historial Pix';

  @override
  String get pix_hub_action_history_subtitle => 'Vea solo movimientos Pix.';

  @override
  String get pix_hub_recent_recipients => 'Contactos recientes';

  @override
  String get pix_hub_view_all => 'Ver todos';

  @override
  String get pix_hub_pending_links => 'Cobros pendientes';

  @override
  String get pix_hub_recent_activity => 'Últimos movimientos';

  @override
  String get pix_hub_manage => 'Gestionar';

  @override
  String get pix_hub_empty_recipients_title => 'Ningún contacto reciente';

  @override
  String get pix_hub_empty_recipients_body =>
      'Los contactos aparecen aquí después del primer pago.';

  @override
  String get pix_hub_empty_links_title => 'Ningún cobro pendiente';

  @override
  String get pix_hub_empty_links_body =>
      'Cree un enlace de pago para recibir de otra persona.';

  @override
  String get pix_hub_empty_transactions_title => 'Ningún movimiento Pix';

  @override
  String get pix_hub_empty_transactions_body =>
      'Los movimientos aparecen aquí después de la primera operación.';

  @override
  String get pix_hub_empty_keys_title => 'Ninguna clave registrada';

  @override
  String get pix_hub_empty_keys_body =>
      'El registro de claves depende de un servicio Pix que Mooze aún no tiene.';

  @override
  String get pix_hub_error_title => 'No se pudo cargar';

  @override
  String get pix_hub_error_body =>
      'Verifique la conexión e inténtelo de nuevo.';

  @override
  String get pix_hub_menu_fees => 'Ver tarifas';

  @override
  String get pix_hub_menu_empty_preview_on => 'Ver estados vacíos';

  @override
  String get pix_hub_menu_empty_preview_off => 'Mostrar datos de demostración';

  @override
  String get pix_hub_send_title => 'Enviar Pix';

  @override
  String get pix_hub_key_input_title => '¿Cuál es la clave Pix?';

  @override
  String get pix_hub_key_input_hint =>
      'Mooze acepta CPF, CNPJ, celular, correo y clave aleatoria. La aplicación verifica solo el formato.';

  @override
  String get pix_hub_key_input_label => 'Clave Pix';

  @override
  String get pix_hub_key_input_placeholder => 'ejemplo@correo.com';

  @override
  String pix_hub_key_detected(String type) {
    return 'Formato reconocido: $type.';
  }

  @override
  String get pix_hub_key_error_empty => 'Informe la clave Pix.';

  @override
  String get pix_hub_key_error_unrecognized =>
      'La clave no corresponde a ningún formato Pix.';

  @override
  String get pix_hub_key_error_document =>
      'Los dígitos verificadores del CPF o del CNPJ no coinciden.';

  @override
  String get pix_hub_key_error_phone =>
      'Informe el celular con código de país y de área. Ejemplo: +5511999990000.';

  @override
  String get pix_hub_key_error_email => 'El correo es inválido.';

  @override
  String get pix_hub_key_error_random =>
      'La clave aleatoria tiene 32 caracteres y cuatro guiones.';

  @override
  String get pix_hub_key_type_cpf => 'CPF';

  @override
  String get pix_hub_key_type_cnpj => 'CNPJ';

  @override
  String get pix_hub_key_type_phone => 'Celular';

  @override
  String get pix_hub_key_type_email => 'Correo';

  @override
  String get pix_hub_key_type_random => 'Clave aleatoria';

  @override
  String get pix_hub_code_input_title => 'Pegue el código Pix';

  @override
  String get pix_hub_code_input_hint =>
      'Mooze verifica la estructura y el dígito verificador del código. Esa verificación no confirma que el cobro exista.';

  @override
  String get pix_hub_code_input_placeholder => '00020126...';

  @override
  String get pix_hub_code_paste => 'Pegar';

  @override
  String get pix_hub_code_sample => 'Usar código de demostración';

  @override
  String get pix_hub_code_read_title => 'Datos leídos del código';

  @override
  String get pix_hub_code_local_check_warning =>
      'Los datos vienen del propio código. Mooze no consultó ninguna institución.';

  @override
  String get pix_hub_code_clipboard_empty => 'El portapapeles está vacío.';

  @override
  String get pix_hub_code_copied => 'Código copiado.';

  @override
  String get pix_hub_code_error_empty => 'Informe el código Pix.';

  @override
  String get pix_hub_code_error_short => 'El código es demasiado corto.';

  @override
  String get pix_hub_code_error_malformed =>
      'El código no sigue el estándar Pix.';

  @override
  String get pix_hub_code_error_not_pix => 'El código no es un cobro Pix.';

  @override
  String get pix_hub_code_error_checksum =>
      'El dígito verificador del código no coincide.';

  @override
  String get pix_hub_scan_permission_title => 'Cámara bloqueada';

  @override
  String get pix_hub_scan_permission_body =>
      'Permita el acceso a la cámara para leer el código QR.';

  @override
  String get pix_hub_scan_open_settings => 'Abrir ajustes';

  @override
  String get pix_hub_scan_unavailable_title => 'Cámara no disponible';

  @override
  String get pix_hub_scan_unavailable_body => 'Use Pix Copiar y Pegar.';

  @override
  String get pix_hub_scan_demo_hint =>
      '¿Sin cámara disponible? Use el código de demostración para probar el flujo.';

  @override
  String get pix_hub_amount_title => 'Monto';

  @override
  String get pix_hub_amount_label => 'Monto del Pix';

  @override
  String get pix_hub_amount_error_empty => 'Informe un monto mayor que cero.';

  @override
  String pix_hub_amount_error_max(String amount) {
    return 'El monto máximo es $amount.';
  }

  @override
  String get pix_hub_amount_fixed_hint =>
      'El código ya define el monto del cobro.';

  @override
  String get pix_hub_description_label => 'Descripción (opcional)';

  @override
  String get pix_hub_description_hint => 'Mensaje para quien recibe';

  @override
  String get pix_hub_review_title => 'Revisar pago';

  @override
  String get pix_hub_review_amount_label => 'Usted va a enviar';

  @override
  String get pix_hub_review_confirm => 'Confirmar y pagar';

  @override
  String get pix_hub_review_disclaimer =>
      'Al confirmar, su billetera envía el monto en DePix al proveedor Pix. No es posible deshacer esta transferencia.';

  @override
  String get pix_hub_result_title => 'Resultado';

  @override
  String get pix_hub_result_success_title => '¡Pago enviado!';

  @override
  String get pix_hub_result_success_body =>
      'El registro entró en el historial de demostración. Ningún valor fue transferido.';

  @override
  String get pix_hub_result_failure_title => 'Pago simulado rechazado';

  @override
  String get pix_hub_result_disclaimer =>
      'Esta pantalla es una demostración. No comprueba una transacción financiera.';

  @override
  String get pix_hub_result_try_again => 'Probar otro monto';

  @override
  String get pix_hub_flow_expired => 'El flujo se reinició. Comience de nuevo.';

  @override
  String get pix_hub_back_to_hub => 'Volver a Pix';

  @override
  String get pix_hub_summary_recipient => 'Para';

  @override
  String get pix_hub_summary_payer => 'De';

  @override
  String get pix_hub_summary_institution => 'Institución';

  @override
  String get pix_hub_summary_document => 'Documento';

  @override
  String get pix_hub_summary_method => 'Forma de envío';

  @override
  String get pix_hub_summary_description => 'Descripción';

  @override
  String get pix_hub_summary_amount => 'Monto';

  @override
  String get pix_hub_summary_date => 'Fecha';

  @override
  String get pix_hub_summary_reference => 'Identificador';

  @override
  String get pix_hub_summary_status => 'Estado';

  @override
  String get pix_hub_summary_type => 'Tipo';

  @override
  String get pix_hub_summary_city => 'Ciudad';

  @override
  String get pix_hub_summary_created_at => 'Creada el';

  @override
  String get pix_hub_summary_expires_at => 'Expira el';

  @override
  String get pix_hub_method_key => 'Clave Pix';

  @override
  String get pix_hub_method_qr => 'Código QR';

  @override
  String get pix_hub_method_copy_paste => 'Copiar y Pegar';

  @override
  String get pix_hub_method_recent => 'Contacto reciente';

  @override
  String get pix_hub_receive_title => 'Recibir Pix';

  @override
  String get pix_hub_receive_from_others => 'Recibir de otra persona';

  @override
  String get pix_hub_receive_qr => 'Cobrar con código QR';

  @override
  String get pix_hub_receive_qr_subtitle =>
      'Informe el monto y el CPF/CNPJ de quien paga para generar el código QR.';

  @override
  String get pix_hub_receive_create_charge => 'Crear cobro';

  @override
  String get pix_hub_receive_create_charge_subtitle =>
      'Genere un código QR y un código Copiar y Pegar.';

  @override
  String get pix_hub_receive_own_wallet => 'Agregar saldo a su billetera';

  @override
  String get pix_hub_receive_deposit_subtitle =>
      'Pague un Pix y reciba el monto en la billetera Mooze.';

  @override
  String get pix_hub_receive_deposit_note =>
      'El depósito usa el servicio real de Mooze y convierte reales en el activo elegido. No es un cobro para otra persona.';

  @override
  String get pix_hub_my_keys => 'Mis claves Pix';

  @override
  String get pix_hub_keys_unavailable_title =>
      'Registro y eliminación no disponibles';

  @override
  String get pix_hub_keys_unavailable_body =>
      'Mooze aún no tiene servicio para registrar o eliminar claves Pix. Las claves de arriba son ficticias y demuestran la pantalla.';

  @override
  String get pix_hub_key_copied => 'Clave copiada.';

  @override
  String pix_hub_key_share_message(String key) {
    return 'Mi clave Pix de demostración: $key';
  }

  @override
  String get pix_hub_copy => 'Copiar';

  @override
  String get pix_hub_share => 'Compartir';

  @override
  String get pix_hub_value_unavailable => 'No informado';

  @override
  String get pix_hub_charge_key_label => 'Clave que recibe';

  @override
  String get pix_hub_charge_create => 'Generar cobro';

  @override
  String pix_hub_charge_error_min(String amount) {
    return 'El monto mínimo es $amount.';
  }

  @override
  String get pix_hub_charge_detail_title => 'Cobro';

  @override
  String get pix_hub_charge_code_label => 'Código Copiar y Pegar';

  @override
  String pix_hub_charge_share_message(String code) {
    return 'Cobro Pix de demostración: $code';
  }

  @override
  String get pix_hub_charge_disclaimer =>
      'El código QR y el código son de demostración. Ningún cobro fue registrado en una institución Pix.';

  @override
  String get pix_hub_charge_create_another => 'Crear otro cobro';

  @override
  String get pix_hub_link_create => 'Crear enlace';

  @override
  String get pix_hub_link_reference_label => 'Identificación';

  @override
  String get pix_hub_link_reference_hint => 'Mensualidad de marzo';

  @override
  String get pix_hub_link_reference_caption => 'Identificación (opcional)';

  @override
  String get pix_hub_link_reference_add => 'Agregar identificación';

  @override
  String get pix_hub_link_reference_edit => 'Editar identificación';

  @override
  String get pix_hub_link_reference_sheet_body =>
      'Un nombre para organizar tus enlaces. Solo tú lo ves y queda guardado en este dispositivo.';

  @override
  String pix_hub_link_amount_error(String min, String max) {
    return 'El monto debe estar entre $min y $max.';
  }

  @override
  String get pix_hub_link_single_use => 'Uso único';

  @override
  String get pix_hub_link_single_use_hint =>
      'El enlace acepta un pago y se cierra.';

  @override
  String get pix_hub_link_reusable => 'Reutilizable';

  @override
  String get pix_hub_link_usage_label => 'Uso';

  @override
  String get pix_hub_link_review => 'Revisar enlace';

  @override
  String get pix_hub_link_confirm => 'Generar enlace';

  @override
  String get pix_hub_link_detail_title => 'Enlace de pago';

  @override
  String get pix_hub_link_url_label => 'Dirección del enlace';

  @override
  String get pix_hub_link_copied => 'Enlace copiado.';

  @override
  String pix_hub_link_share_message(String url) {
    return 'Paga con Pix: $url';
  }

  @override
  String get pix_hub_link_paid_at => 'Pagado el';

  @override
  String get pix_hub_link_open_amount => 'Monto libre';

  @override
  String get pix_hub_link_status_pending => 'Pendiente';

  @override
  String get pix_hub_link_status_paid => 'Pagado';

  @override
  String get pix_hub_link_status_expired => 'Expirado';

  @override
  String get pix_hub_link_status_revoked => 'Desactivado';

  @override
  String get pix_hub_link_no_reference => 'Enlace de pago';

  @override
  String get pix_hub_link_asset_title => 'Recibir en';

  @override
  String get pix_hub_link_asset_label => 'Recibe en';

  @override
  String get pix_hub_link_revoke => 'Desactivar enlace';

  @override
  String get pix_hub_link_revoke_title => '¿Desactivar este enlace?';

  @override
  String get pix_hub_link_revoke_body =>
      'Nadie más podrá pagar con este enlace. Los pagos ya iniciados continúan.';

  @override
  String get pix_hub_link_revoke_confirm => 'Desactivar';

  @override
  String get pix_hub_link_revoked => 'Enlace desactivado.';

  @override
  String get pix_hub_link_disclaimer =>
      'Quien abre el enlace paga con Pix, y el valor llega a su billetera en el activo elegido.';

  @override
  String get pix_hub_link_step_created => 'Creado';

  @override
  String get pix_hub_link_step_waiting => 'Esperando';

  @override
  String get pix_hub_link_share_action => 'Compartir enlace';

  @override
  String get pix_hub_link_share_action_subtitle => 'Envíalo a quien va a pagar';

  @override
  String get pix_hub_link_qr_action => 'Mostrar código QR';

  @override
  String get pix_hub_link_qr_action_subtitle => 'Para pagar en persona';

  @override
  String get pix_hub_link_qr_caption =>
      'Muestra el código QR o comparte el enlace';

  @override
  String get pix_hub_link_actions => 'Más acciones';

  @override
  String pix_hub_link_share_message_amount(String amount, String url) {
    return 'Paga $amount con Pix: $url';
  }

  @override
  String get pix_hub_link_inactive_paid =>
      'Este enlace ya fue pagado y no recibe otro pago.';

  @override
  String get pix_hub_link_inactive_expired =>
      'Este enlace expiró y no recibe más pagos.';

  @override
  String get pix_hub_link_inactive_revoked =>
      'Este enlace fue desactivado y no recibe más pagos. Los pagos ya iniciados continúan.';

  @override
  String get pix_hub_link_level_locked_title =>
      'Disponible a partir del nivel Plata';

  @override
  String get pix_hub_link_level_locked_body =>
      'Tu nivel es Bronce. Sigue usando Pix en Mooze para subir de nivel y desbloquear los enlaces de pago.';

  @override
  String get pix_hub_link_level_locked_tag => 'Desde Plata';

  @override
  String get pix_hub_link_level_view => 'Ver mi nivel';

  @override
  String get pix_hub_history_filter_all => 'Todo';

  @override
  String get pix_hub_history_filter_sent => 'Enviados';

  @override
  String get pix_hub_history_filter_received => 'Recibidos';

  @override
  String get pix_hub_tx_kind_sent => 'Pix enviado';

  @override
  String get pix_hub_tx_kind_received => 'Pix recibido';

  @override
  String get pix_hub_tx_kind_deposit => 'Depósito en la billetera';

  @override
  String get pix_hub_tx_kind_payment_link => 'Enlace de pago';

  @override
  String get pix_hub_tx_status_completed => 'Completado';

  @override
  String get pix_hub_tx_status_pending => 'En proceso';

  @override
  String get pix_hub_tx_status_failed => 'Falló';

  @override
  String get pix_hub_tx_detail_title => 'Detalles del movimiento';

  @override
  String get pix_hub_tx_detail_disclaimer =>
      'Este registro es ficticio. No es un comprobante de pago.';

  @override
  String get pix_hub_failure_load => 'No se pudieron cargar los datos.';

  @override
  String get pix_hub_failure_declined =>
      'La simulación rechazó el pago. El saldo de demostración es de R\$ 2.500,00.';

  @override
  String get pix_hub_failure_recipient =>
      'Ningún receptor corresponde a estos datos.';

  @override
  String get pix_hub_failure_amount =>
      'El monto está fuera del límite aceptado.';

  @override
  String get pix_hub_failure_unknown => 'Algo salió mal. Inténtelo de nuevo.';

  @override
  String get pix_hub_failure_network =>
      'Sin conexión. Verifique su internet e inténtelo de nuevo.';

  @override
  String get pix_hub_failure_session =>
      'No fue posible validar su sesión. Inténtelo de nuevo.';

  @override
  String get pix_hub_failure_not_eligible =>
      'Su cuenta aún no puede crear enlaces de pago. Suba de nivel para habilitar esta función.';

  @override
  String get pix_hub_failure_rate_limited =>
      'Demasiados intentos. Espere un momento e inténtelo de nuevo.';

  @override
  String get pix_hub_failure_unavailable =>
      'No se pudo completar ahora. Inténtelo de nuevo más tarde.';

  @override
  String get pix_hub_failure_invalid_response =>
      'No se pudo completar la operación. Inténtelo de nuevo.';

  @override
  String get pix_hub_failure_wallet =>
      'No fue posible obtener una dirección de su billetera. Inténtelo de nuevo.';

  @override
  String get pix_hub_subtitle => 'Envíe, reciba y gestione sus pagos por Pix.';

  @override
  String get pix_hub_other_operations => 'Otras operaciones';

  @override
  String get pix_hub_action_pending => 'Cobros pendientes';

  @override
  String get pix_hub_action_pending_subtitle =>
      'Vea y elimine cobros abiertos.';

  @override
  String get pix_hub_action_other_transactions => 'Otras transacciones';

  @override
  String get pix_hub_action_other_transactions_subtitle =>
      'Historiales, enlaces y tarifas del Pix.';

  @override
  String get pix_hub_info_title => 'Cómo funciona Pix';

  @override
  String get pix_hub_info_send_title => 'Envío y recepción';

  @override
  String get pix_hub_info_send_body =>
      'El envío de Pix usa su saldo de DePix. El proveedor Pix paga al destinatario, y la tarifa de la red Liquid se paga en L-BTC. Los cobros, las claves y los enlaces aún usan datos ficticios.';

  @override
  String get pix_hub_info_deposit_title => 'Depósito en la billetera';

  @override
  String get pix_hub_info_deposit_body =>
      'El depósito usa el servicio real de Mooze. El monto en reales se convierte en el activo que usted elija en la billetera.';

  @override
  String get pix_hub_send_method_question => '¿Cómo quiere enviar?';

  @override
  String get pix_hub_send_method_qr_description =>
      'Escanee el código del receptor.';

  @override
  String get pix_hub_send_method_code_description => 'Pegue el código Pix.';

  @override
  String get pix_hub_send_method_recent_description =>
      'Personas a las que ya envió.';

  @override
  String get pix_hub_key_type_label => 'Tipo de clave';

  @override
  String get pix_hub_key_hint_cpf => '000.000.000-00';

  @override
  String get pix_hub_key_hint_cnpj => '00.000.000/0000-00';

  @override
  String get pix_hub_key_hint_phone => 'ej: 11 98765-4321';

  @override
  String get pix_hub_key_hint_email => 'nombre@correo.com';

  @override
  String get pix_hub_key_hint_random => '00000000-0000-0000-0000-000000000000';

  @override
  String get pix_hub_summary_payment_method => 'Forma de pago';

  @override
  String get pix_hub_review_edit => 'Cambiar datos';

  @override
  String pix_hub_review_key_chip(String type) {
    return 'Clave Pix ($type)';
  }

  @override
  String pix_hub_result_to(String name) {
    return 'Para $name';
  }

  @override
  String get pix_hub_result_datetime => 'Fecha y hora';

  @override
  String get pix_hub_result_details => 'Ver detalles';

  @override
  String get pix_hub_deposit_gate_title => 'Antes de depositar';

  @override
  String get pix_hub_deposit_gate_subtitle =>
      'Los depósitos usan el CPF/CNPJ del pagador marcado como \"Mi usuario\". Revíselo y confirme el aviso de abajo.';

  @override
  String get pix_hub_deposit_cpf_hint =>
      'Mooze verifica el formato y los dígitos verificadores. La aplicación no confirma quién es el titular de la cuenta bancaria.';

  @override
  String get pix_hub_deposit_notice_title => 'Importante';

  @override
  String get pix_hub_deposit_notice_body =>
      'Para hacer depósitos vía Pix, usted debe usar una cuenta bancaria a su propio nombre, registrada bajo el mismo CPF registrado en Mooze. No use cuentas bancarias de terceros.';

  @override
  String get pix_hub_deposit_notice_ack => 'Leí y entendí el aviso.';

  @override
  String get pix_hub_deposit_notice_screen_title => 'Aviso sobre depósitos';

  @override
  String get pix_hub_deposit_cpf_stored_label => 'CPF/CNPJ del pagador';

  @override
  String get pix_hub_deposit_cpf_missing =>
      'Ningún pagador marcado como \"Mi usuario\".';

  @override
  String get pix_hub_deposit_change_cpf => 'Cambiar pagador';

  @override
  String get pix_deposit_own_payer_required_title => 'Registre su CPF/CNPJ';

  @override
  String get pix_deposit_own_payer_required_body =>
      'Para depositar, registre en Pagadores favoritos el CPF/CNPJ del titular de la cuenta que paga sus depósitos y márquelo como \"Mi usuario\".';

  @override
  String get pix_deposit_own_payer_required_action =>
      'Ir a Pagadores favoritos';

  @override
  String get pix_deposit_own_payer_step_add_title =>
      'Registre al titular de la cuenta';

  @override
  String get pix_deposit_own_payer_step_add_body =>
      'En Pagadores favoritos, agregue el CPF/CNPJ del titular de la cuenta bancaria que paga sus depósitos.';

  @override
  String get pix_deposit_own_payer_step_mark_title =>
      'Marque como \"Mi usuario\"';

  @override
  String get pix_deposit_own_payer_step_mark_body =>
      'En el menú de ese pagador, toque \"Marcar como mi usuario\". Los depósitos pasan a usar su documento.';

  @override
  String get pix_hub_pending_deposits => 'Depósitos en curso';

  @override
  String get pix_hub_pending_deposits_empty_title => 'Ningún depósito en curso';

  @override
  String get pix_hub_pending_deposits_empty_body =>
      'Los depósitos que esperan pago aparecen aquí.';

  @override
  String get pix_hub_pending_deposits_note =>
      'Mooze no cancela un depósito en curso. El cobro deja de valer cuando expira.';

  @override
  String get pix_hub_pending_links_section => 'Enlaces de pago';

  @override
  String get pix_hub_pending_remove_title => '¿Eliminar enlace?';

  @override
  String pix_hub_pending_remove_body(String reference) {
    return 'El enlace \"$reference\" sale de la lista de demostración.';
  }

  @override
  String get pix_hub_pending_remove_confirm => 'Eliminar';

  @override
  String get pix_hub_pending_removed => 'Enlace eliminado.';

  @override
  String get pix_hub_other_section_history => 'Historiales';

  @override
  String get pix_hub_other_deposit_history => 'Historial de depósitos';

  @override
  String get pix_hub_other_deposit_history_subtitle =>
      'Sus depósitos reales por Pix.';

  @override
  String get pix_hub_other_section_tools => 'Herramientas';

  @override
  String get pix_hub_other_recipients_subtitle =>
      'Personas a las que ya envió.';

  @override
  String get pix_hub_other_fees_subtitle => 'Vea las tarifas aplicadas.';

  @override
  String get pix_hub_preferences => 'Preferencias';

  @override
  String get pix_hub_preferences_limits => 'Mis límites';

  @override
  String get pix_hub_preferences_limits_subtitle =>
      'Vea los límites del Pix en su cuenta.';

  @override
  String get pix_hub_preferences_level => 'Mi nivel';

  @override
  String get pix_hub_preferences_level_subtitle =>
      'Vea su nivel actual y cómo subir de nivel.';

  @override
  String get pix_hub_limits_subtitle =>
      'Los valores de abajo vienen de su cuenta Mooze.';

  @override
  String get pix_hub_limits_how_it_works => 'Cómo funcionan los límites';

  @override
  String get pix_hub_shortcut_receive_description =>
      'Comparta un enlace de pago o genere un código QR';

  @override
  String get pix_hub_tour_receive_title => 'Recibir';

  @override
  String get pix_hub_tour_receive_body =>
      'Para que alguien te pague por Pix: envía un enlace de pago o genera un código QR. El dinero llega a tu billetera.';

  @override
  String get pix_hub_tour_send_title => 'Enviar';

  @override
  String get pix_hub_tour_send_body =>
      'Para pagarle a alguien por Pix. El dinero sale de tu saldo de DePix.';

  @override
  String get pix_hub_tour_deposit_title => 'Depositar';

  @override
  String get pix_hub_tour_deposit_body =>
      'Para poner dinero en la billetera: haz un Pix desde una cuenta bancaria a tu nombre. Tú eliges en qué moneda entra el dinero.';

  @override
  String get pix_hub_tour_scan_title => 'Pagar con la cámara';

  @override
  String get pix_hub_tour_scan_body =>
      'Toca aquí para leer el código QR de un cobro y pagar más rápido.';

  @override
  String get pix_hub_tour_pending_title => 'Pix en curso';

  @override
  String get pix_hub_tour_pending_body =>
      'Un Pix que enviaste y que aún no terminó queda aquí. Tócalo para ver cómo va.';

  @override
  String get pix_hub_tour_operations_title => 'Más opciones';

  @override
  String get pix_hub_tour_operations_body =>
      'Aquí pagas con clave Pix, código QR o Pix Copiar y Pegar, creas enlaces de pago y ves el historial de Pix.';

  @override
  String get pix_hub_tour_preferences_title => 'Límites y nivel';

  @override
  String get pix_hub_tour_preferences_body =>
      'Aquí ves tus límites de Pix y tu nivel. Cuanto mayor tu nivel, mayor tu límite.';

  @override
  String get pix_hub_failure_invalid_request =>
      'Los datos fueron rechazados. Revise la clave, el CPF/CNPJ y el monto.';

  @override
  String get pix_hub_failure_limit_exceeded =>
      'El monto supera su límite actual, o su cuenta aún no puede enviar Pix.';

  @override
  String get pix_hub_failure_provider_refused =>
      'El proveedor Pix rechazó el envío. Verifique que la clave pertenezca al CPF/CNPJ informado.';

  @override
  String pix_hub_failure_provider_refused_reason(String reason) {
    return 'El proveedor Pix rechazó el envío. Ningún valor salió de su billetera. Motivo informado por el proveedor: $reason';
  }

  @override
  String pix_hub_failure_daily_limit(String limit) {
    return 'Este envío supera el límite diario de $limit que el proveedor Pix acepta para esta clave. Ningún valor salió de su billetera. Pruebe un monto menor o envíelo mañana.';
  }

  @override
  String get pix_hub_failure_daily_limit_no_amount =>
      'Este envío supera el límite diario que el proveedor Pix acepta para esta clave. Ningún valor salió de su billetera. Pruebe un monto menor o envíelo mañana.';

  @override
  String get pix_hub_failure_outcome_unknown =>
      'El servicio no confirmó la solicitud. Ningún valor salió de su billetera. Intente de nuevo en unos minutos.';

  @override
  String get pix_hub_failure_quote_mismatch =>
      'La cotización no coincide con la solicitud. No se envió ningún valor. Intente de nuevo.';

  @override
  String get pix_hub_failure_quote_expired =>
      'La cotización venció. Pida una nueva cotización para continuar.';

  @override
  String get pix_hub_failure_insufficient_funds =>
      'Su saldo de DePix no cubre este envío y la tarifa.';

  @override
  String get pix_hub_failure_insufficient_fee_asset =>
      'Necesita L-BTC para pagar la tarifa de la red Liquid.';

  @override
  String get pix_hub_failure_funding_failed =>
      'La billetera no pudo armar la transferencia de DePix. Ningún valor salió de su billetera.';

  @override
  String get pix_hub_failure_review_changed =>
      'La transferencia se armó de nuevo. Ningún valor salió de su billetera. Revise la tarifa de la red Liquid y confirme otra vez.';

  @override
  String get pix_hub_failure_wallet_busy =>
      'Otra operación de la billetera está en curso. Ningún valor salió de su billetera. Intente de nuevo en unos instantes.';

  @override
  String get pix_hub_failure_unsupported_code =>
      'Este código no tiene clave Pix. Mooze solo paga códigos con clave.';

  @override
  String get pix_hub_tax_id_label => 'CPF o CNPJ del titular de la clave';

  @override
  String get pix_hub_tax_id_hint => '000.000.000-00';

  @override
  String get pix_hub_tax_id_help =>
      'El proveedor Pix verifica que la clave pertenezca a este documento. Mooze no guarda el número.';

  @override
  String get pix_hub_tax_id_error_empty => 'Ingrese el CPF o CNPJ.';

  @override
  String get pix_hub_tax_id_error_invalid => 'CPF o CNPJ inválido.';

  @override
  String pix_hub_amount_error_min(String amount) {
    return 'El monto mínimo es $amount.';
  }

  @override
  String get pix_hub_amount_error_balance =>
      'Su saldo de DePix no cubre este monto.';

  @override
  String pix_hub_amount_balance(String amount) {
    return 'Saldo disponible: $amount';
  }

  @override
  String get pix_hub_amount_fee_hint =>
      'La tarifa del proveedor Pix aparece en la revisión y se suma al monto en DePix.';

  @override
  String get pix_hub_summary_code_name => 'Nombre en el código';

  @override
  String get pix_hub_code_no_key => 'Sin clave Pix (código dinámico)';

  @override
  String get pix_hub_review_receives => 'El destinatario recibe';

  @override
  String get pix_hub_review_provider_fee => 'Tarifa del proveedor Pix';

  @override
  String get pix_hub_review_depix_debit => 'Sale de su billetera';

  @override
  String get pix_hub_review_network_fee => 'Tarifa de la red Liquid';

  @override
  String pix_hub_review_network_fee_value(String amount) {
    return '$amount sats (L-BTC)';
  }

  @override
  String get pix_hub_review_owner_document =>
      'Documento del titular de la clave';

  @override
  String pix_hub_review_deadline(String time) {
    return 'Pague antes de $time';
  }

  @override
  String pix_hub_review_time_left(String time) {
    return 'Quedan $time';
  }

  @override
  String get pix_hub_review_expired => 'Esta cotización venció.';

  @override
  String get pix_hub_review_new_quote => 'Pedir nueva cotización';

  @override
  String get pix_hub_result_processing_title => 'Pix en proceso';

  @override
  String get pix_hub_result_processing_body =>
      'Su DePix fue enviado. El proveedor Pix está procesando la transferencia. Esto puede tardar unos minutos.';

  @override
  String get pix_hub_result_completed_title => 'Pix entregado';

  @override
  String get pix_hub_result_completed_body =>
      'El proveedor Pix confirmó el pago al destinatario.';

  @override
  String get pix_hub_result_failed_title => 'Pix no completado';

  @override
  String get pix_hub_result_refunded_body =>
      'El proveedor devolvió el depósito a su dirección de reembolso.';

  @override
  String get pix_hub_result_failed_body =>
      'El proveedor cerró la solicitud sin pagar el Pix. Si el DePix no vuelve a su billetera, contacte al soporte con el ID de la solicitud.';

  @override
  String get pix_hub_result_unknown_title => 'Resultado no confirmado';

  @override
  String get pix_hub_result_unknown_body =>
      'No pudimos confirmar si la transferencia de DePix llegó a la red. No pague de nuevo. Siga el estado abajo.';

  @override
  String get pix_hub_result_polling_stopped =>
      'El estado aún no cambió. Actualice más tarde.';

  @override
  String get pix_hub_result_status_error =>
      'No fue posible actualizar el estado.';

  @override
  String get pix_hub_result_refresh => 'Actualizar estado';

  @override
  String get pix_hub_result_receipt => 'Abrir comprobante';

  @override
  String get pix_hub_result_copy_id => 'Copiar ID de la solicitud';

  @override
  String get pix_hub_result_id_copied => 'ID copiado.';

  @override
  String get pix_hub_summary_withdrawal_id => 'ID de la solicitud';

  @override
  String get pix_hub_summary_funding_txid => 'Transacción Liquid';

  @override
  String get pix_hub_summary_end_to_end => 'ID de extremo a extremo';

  @override
  String get pix_hub_summary_refund => 'Monto devuelto';

  @override
  String get pix_hub_withdrawal_status_checking => 'Consultando…';

  @override
  String get pix_hub_withdrawal_status_creating => 'Creando';

  @override
  String get pix_hub_withdrawal_status_rejected => 'Rechazado';

  @override
  String get pix_hub_withdrawal_status_uncertain => 'En verificación';

  @override
  String get pix_hub_withdrawal_status_unsent => 'Esperando el depósito';

  @override
  String get pix_hub_withdrawal_status_sending => 'Enviando el Pix';

  @override
  String get pix_hub_withdrawal_status_sent => 'Pix entregado';

  @override
  String get pix_hub_withdrawal_status_error => 'Error en el proveedor';

  @override
  String get pix_hub_withdrawal_status_canceled => 'Cancelado';

  @override
  String get pix_hub_withdrawal_status_refunded => 'Devuelto';

  @override
  String get pix_hub_withdrawal_status_replaced => 'Reemplazado';

  @override
  String get pix_hub_withdrawal_status_unknown => 'Desconocido';

  @override
  String get pix_hub_pending_withdrawals_title => 'Pix en curso';

  @override
  String pix_hub_pending_withdrawal_item(String amount, String key) {
    return '$amount para $key';
  }

  @override
  String get pix_hub_pending_withdrawal_hint => 'Toque para ver el estado.';

  @override
  String get pix_hub_send_key_title => '¿A quién quiere transferir?';

  @override
  String get pix_hub_send_key_label => 'Ingrese el dato de quien va a recibir';

  @override
  String get pix_hub_send_key_hint => 'CPF/CNPJ, celular, correo o clave Pix';

  @override
  String get pix_hub_send_key_scan => 'Escanear código QR';

  @override
  String get pix_hub_send_key_clear => 'Borrar';

  @override
  String get pix_hub_send_key_code_detected =>
      'Código Pix Copiar y Pegar reconocido.';

  @override
  String get pix_hub_send_key_ambiguous =>
      '¿Este número es un CPF o un celular?';

  @override
  String get pix_hub_amount_question => '¿Cuánto quiere transferir?';

  @override
  String get pix_hub_tax_id_valid => 'Documento válido';

  @override
  String get pix_deposits_empty_title => 'No se encontraron depósitos PIX';

  @override
  String get pix_deposits_empty_message => 'Tus depósitos PIX aparecerán aquí';

  @override
  String get pix_deposits_load_error_title =>
      'Error al cargar los depósitos PIX';

  @override
  String get pix_deposits_load_error_message => 'Inténtalo de nuevo más tarde';

  @override
  String get offline_indicator_tooltip =>
      'La app está sin conexión - usando precios en caché';

  @override
  String update_version_label(String version) {
    return 'Versión $version';
  }

  @override
  String get human_verification_payment_label => 'Pago de verificación';

  @override
  String get tx_status_replaced => 'Reemplazado';

  @override
  String get tx_status_replaced_fem => 'Reemplazada';

  @override
  String get tx_detail_replaced_note =>
      'Otra transacción que gasta las mismas monedas reemplazó a esta, como una aceleración. Esta no movió dinero: el pago sale una sola vez.';

  @override
  String get tx_speed_up_action => 'Acelerar';

  @override
  String get tx_speed_up_subtitle => 'Pagar una comisión mayor';

  @override
  String get tx_speed_up_blocked => 'Otro pago se está verificando';

  @override
  String get speed_up_title => 'Acelerar transacción';

  @override
  String get speed_up_intro =>
      'Paga una comisión mayor para que la red confirme este pago antes. El destinatario y el monto siguen iguales; la comisión extra sale de tu cambio.';

  @override
  String get speed_up_current_fee => 'Comisión actual';

  @override
  String get speed_up_new_fee => 'Nueva comisión';

  @override
  String get speed_up_extra_fee => 'Comisión extra';

  @override
  String get speed_up_fee_rate => 'Comisión por vbyte';

  @override
  String get speed_up_recipient_gets => 'El destinatario recibe';

  @override
  String speed_up_min_rate(String rate) {
    return 'Mínimo para acelerar: $rate sat/vB';
  }

  @override
  String speed_up_rate_too_low(String rate) {
    return 'La nueva tasa debe ser de al menos $rate sat/vB para reemplazar esta transacción.';
  }

  @override
  String speed_up_use_rate(String rate) {
    return 'Usar $rate sat/vB';
  }

  @override
  String speed_up_change_too_small(String rate) {
    return 'El cambio de esta transacción no paga esa tasa. El máximo es $rate sat/vB.';
  }

  @override
  String get speed_up_no_change =>
      'Esta transacción no tiene cambio para pagar la comisión extra, así que no se puede acelerar.';

  @override
  String get speed_up_unavailable =>
      'Esta transacción ya no se puede acelerar: fue confirmada o reemplazada.';

  @override
  String get speed_up_pending_operation =>
      'Otro pago de esta billetera está sin confirmar. Acelera este cuando se verifique.';

  @override
  String get speed_up_has_descendants =>
      'Otro envío de esta billetera ya usa el cambio de esta transacción. Acelerarla cancelaría ese envío.';

  @override
  String get speed_up_review_again =>
      'La revisión expiró o la billetera cambió. Revisa la aceleración de nuevo.';

  @override
  String get speed_up_review => 'Revisar aceleración';

  @override
  String get speed_up_change_rate => 'Cambiar tasa';

  @override
  String get speed_up_extra_from_change =>
      'La comisión extra sale del cambio de esta transacción. No se usa ninguna otra moneda.';

  @override
  String get speed_up_sent_title => 'Transacción acelerada';

  @override
  String get speed_up_sent_body =>
      'La nueva comisión está en la red. En el historial, la transacción anterior aparece como reemplazada.';

  @override
  String get speed_up_failed =>
      'No se pudo acelerar esta transacción. Inténtalo de nuevo.';

  @override
  String get cross_chain_common_entry_send_liquid => 'Enviar por Liquid';

  @override
  String cross_chain_common_usdt_amount(String amount) {
    return '$amount USDT';
  }

  @override
  String cross_chain_common_minutes_range(String min, String max) {
    return '$min a $max min';
  }

  @override
  String get cross_chain_common_home => 'Volver al inicio';

  @override
  String get cross_chain_common_retry => 'Intentar de nuevo';

  @override
  String get cross_chain_common_provider_note =>
      'La conversión la hace SideShift.';

  @override
  String cross_chain_common_powered_by(String provider) {
    return 'Powered by $provider';
  }

  @override
  String cross_chain_common_coins_or(String first, String second) {
    return '$first o $second';
  }

  @override
  String cross_chain_common_networks_more(String networks, String count) {
    return '$networks y $count redes más';
  }

  @override
  String cross_chain_common_coin_amount(String amount, String coin) {
    return '$amount $coin';
  }

  @override
  String get cross_chain_send_title => 'Enviar a otra red';

  @override
  String get cross_chain_send_network_label => 'Red de destino';

  @override
  String get cross_chain_send_address_label => 'Dirección de destino';

  @override
  String get cross_chain_send_address_hint => 'Pega o escanea la dirección';

  @override
  String get cross_chain_send_address_whitespace =>
      'La dirección tiene espacios o saltos de línea. Cópiala de nuevo sin ellos.';

  @override
  String cross_chain_send_address_malformed(String network) {
    return 'Esta no es una dirección válida en la red $network.';
  }

  @override
  String cross_chain_send_address_other_network(String network) {
    return 'Esta dirección no es de la red $network.';
  }

  @override
  String get cross_chain_send_address_unsupported_network =>
      'Esta dirección es de una red que todavía no está disponible aquí.';

  @override
  String get cross_chain_send_address_no_match =>
      'Esta dirección no es de ninguna red disponible aquí.';

  @override
  String get cross_chain_send_address_liquid =>
      'Esta es una dirección Liquid. Para ella, usa Enviar por Liquid.';

  @override
  String cross_chain_send_switch_title(String network) {
    return 'Esta dirección es de la red $network';
  }

  @override
  String get cross_chain_send_switch_body =>
      'Comprueba que la billetera o la tarjeta que va a recibir usa esa red.';

  @override
  String cross_chain_send_switch_action(String network) {
    return 'Usar $network';
  }

  @override
  String get cross_chain_send_several_title =>
      'Esta dirección existe en más de una red';

  @override
  String get cross_chain_send_several_body =>
      'Elige la red de la billetera o la tarjeta que va a recibir. En la red equivocada, el monto se puede perder.';

  @override
  String get cross_chain_send_amount_label => 'Monto';

  @override
  String get cross_chain_send_amount_max_tooltip =>
      'Usar el mayor monto posible';

  @override
  String cross_chain_send_amount_limits(String min, String max) {
    return 'Mínimo $min · máximo $max';
  }

  @override
  String get cross_chain_send_amount_limits_loading =>
      'Consultando los límites de la red…';

  @override
  String get cross_chain_send_amount_limits_failed =>
      'No se pudieron consultar los límites de esta red.';

  @override
  String get cross_chain_send_amount_choose_network =>
      'Elige la red para ver el mínimo y el máximo.';

  @override
  String get cross_chain_send_amount_invalid => 'Ingresa un monto válido.';

  @override
  String cross_chain_send_amount_below_min(String amount) {
    return 'El mínimo para esta red es $amount.';
  }

  @override
  String cross_chain_send_amount_above_max(String amount) {
    return 'El máximo para esta red es $amount.';
  }

  @override
  String get cross_chain_send_amount_above_balance =>
      'No tienes suficiente USDT.';

  @override
  String get cross_chain_send_continue => 'Ver cotización';

  @override
  String get cross_chain_send_unavailable_title =>
      'Envío a otras redes no disponible';

  @override
  String get cross_chain_send_unavailable_body =>
      'Ahora no es posible enviar USDT a otras redes. Aún puedes enviar por Liquid.';

  @override
  String get cross_chain_send_scan_title => 'Escanear dirección';

  @override
  String cross_chain_send_scan_detail(String networks) {
    return 'Direcciones de $networks';
  }

  @override
  String get cross_chain_send_review_title => 'Revisa el envío';

  @override
  String get cross_chain_send_review_destination => 'Destino';

  @override
  String get cross_chain_send_review_amount_sent => 'Monto enviado';

  @override
  String get cross_chain_send_review_liquid_fee => 'Comisión de la red Liquid';

  @override
  String cross_chain_send_review_liquid_fee_value(String sats) {
    return '~$sats sats de L-BTC';
  }

  @override
  String cross_chain_send_review_liquid_fee_max(String sats) {
    return 'Como máximo $sats sats';
  }

  @override
  String get cross_chain_send_review_rate => 'Tasa de conversión';

  @override
  String cross_chain_send_review_rate_value(String rate, String coin) {
    return '1 USDT ≈ $rate $coin';
  }

  @override
  String get cross_chain_send_review_time => 'Tiempo estimado';

  @override
  String get cross_chain_send_review_fee_note =>
      'La comisión de red de SideShift ya está incluida en la tasa de conversión y en el monto estimado recibido.';

  @override
  String get cross_chain_send_review_notes_title =>
      'Revisa la red y la dirección';

  @override
  String get cross_chain_send_review_notes_irreversible =>
      'Un envío a la dirección o la red equivocada no se puede deshacer.';

  @override
  String cross_chain_send_review_expires_in(String time) {
    return 'Cotización válida por $time';
  }

  @override
  String get cross_chain_send_review_expired =>
      'La cotización expiró. Actualízala para ver los montos de ahora.';

  @override
  String get cross_chain_send_review_refresh => 'Actualizar cotización';

  @override
  String get cross_chain_send_review_confirm => 'Desliza para enviar';

  @override
  String get cross_chain_send_review_edit => 'Editar';

  @override
  String get cross_chain_send_review_not_sent =>
      'Este envío no se hizo. Actualiza la cotización para intentarlo de nuevo.';

  @override
  String get cross_chain_send_sent_title => 'Enviado para conversión';

  @override
  String cross_chain_send_sent_body(String network, String coin) {
    return 'El USDT salió de tu billetera y fue a SideShift, que envía $coin en la red $network. La transferencia termina solo cuando el monto se confirme en el destino.';
  }

  @override
  String get cross_chain_send_sent_track => 'Seguir la transferencia';

  @override
  String get cross_chain_send_unknown_title => 'Resultado desconocido';

  @override
  String get cross_chain_send_unknown_broadcast_body =>
      'No sabemos si el pago llegó a la red Liquid. No envíes de nuevo: la app lo verifica sola y muestra el resultado en el seguimiento.';

  @override
  String get cross_chain_send_unknown_generic_body =>
      'No sabemos si el envío se hizo. No lo intentes de nuevo ahora: espera unos minutos y revisa el historial.';

  @override
  String get cross_chain_send_coin_same => 'Misma moneda, otra red';

  @override
  String get cross_chain_send_coin_converted => 'Convertido desde USDT';

  @override
  String cross_chain_send_route_note(String coin, String network) {
    return 'Envías USDT de Liquid; llega $coin a $network.';
  }

  @override
  String cross_chain_send_route_note_any(String coin) {
    return 'Envías USDT de Liquid; llega $coin a la red que elijas.';
  }

  @override
  String cross_chain_send_address_other_coin(String coin) {
    return 'Esta dirección es de una red disponible solo para $coin. Para usarla, elige $coin arriba.';
  }

  @override
  String get cross_chain_send_address_choose_coin =>
      'Esta dirección existe en más de una red. Elige arriba la moneda que va a recibir.';

  @override
  String cross_chain_send_review_approx(String amount) {
    return '~$amount';
  }

  @override
  String cross_chain_send_review_destination_route(
    String coin,
    String network,
  ) {
    return '$coin en $network';
  }

  @override
  String get cross_chain_error_invalid_address =>
      'La dirección no es válida en esta red.';

  @override
  String get cross_chain_error_pair_not_allowed =>
      'Esta conversión no está disponible ahora.';

  @override
  String get cross_chain_error_invalid_input =>
      'Algún dato del pedido no fue aceptado. Revísalo e inténtalo de nuevo.';

  @override
  String get cross_chain_error_account_blocked =>
      'Tu cuenta no puede usar transferencias entre redes.';

  @override
  String get cross_chain_error_region_blocked =>
      'SideShift no atiende tu región.';

  @override
  String get cross_chain_error_not_found => 'Transferencia no encontrada.';

  @override
  String get cross_chain_error_provider_rejected =>
      'SideShift rechazó el pedido. Prueba otro monto o inténtalo más tarde.';

  @override
  String get cross_chain_error_too_many_open_shifts =>
      'Ya tienes el máximo de transferencias esperando depósito. Termina una o espera: vencen solas en un máximo de 15 minutos.';

  @override
  String cross_chain_error_too_many_open_shifts_wait(
    String count,
    String minutes,
  ) {
    return 'Ya tienes $count transferencias esperando depósito, el máximo permitido. Vencen solas: espera unos $minutes min para hacer otra.';
  }

  @override
  String get cross_chain_error_below_min =>
      'El monto está por debajo del mínimo que acepta SideShift. Auméntalo.';

  @override
  String get cross_chain_error_above_max =>
      'El monto está por encima del máximo que acepta SideShift. Redúcelo.';

  @override
  String get cross_chain_error_quote_used =>
      'Esta cotización ya fue usada. Revisa en el historial si la operación ya aparece. Si no, pide una nueva cotización.';

  @override
  String get cross_chain_error_creation_in_progress =>
      'Otro pedido tuyo aún se está creando. Espera unos segundos e inténtalo de nuevo.';

  @override
  String get cross_chain_error_pair_unavailable =>
      'SideShift no tiene precio para esta conversión ahora. Inténtalo de nuevo en unos minutos.';

  @override
  String get cross_chain_error_temporarily_unavailable =>
      'Servicio no disponible en este momento. No se creó nada. Espera unos minutos e inténtalo de nuevo.';

  @override
  String get cross_chain_error_rate_limited =>
      'Demasiados intentos en poco tiempo. Espera un minuto e inténtalo de nuevo.';

  @override
  String get cross_chain_error_not_configured =>
      'Las transferencias entre redes no están disponibles ahora.';

  @override
  String get cross_chain_error_unavailable =>
      'SideShift no está disponible ahora. No se creó nada. Inténtalo más tarde.';

  @override
  String get cross_chain_error_outcome_unknown =>
      'No sabemos si la transferencia se creó. No se pagó nada. No lo intentes de nuevo ahora: espera unos minutos y revisa el historial.';

  @override
  String get cross_chain_error_session =>
      'No se pudo confirmar tu sesión. Inténtalo de nuevo en un momento.';

  @override
  String get cross_chain_error_network =>
      'Sin conexión. Revisa internet e inténtalo de nuevo.';

  @override
  String get cross_chain_error_timeout =>
      'La respuesta tardó demasiado. Inténtalo de nuevo.';

  @override
  String get cross_chain_error_shift_mismatch =>
      'SideShift devolvió datos distintos del pedido. No se pagó nada. Inténtalo de nuevo.';

  @override
  String get cross_chain_error_quote_expired =>
      'La cotización expiró. Actualízala para ver los montos de ahora.';

  @override
  String get cross_chain_error_fee_limit_exceeded =>
      'La comisión de la red Liquid subió por encima del máximo aceptado. No se envió nada.';

  @override
  String get cross_chain_error_insufficient_funds =>
      'Saldo insuficiente de USDT, o de L-BTC para la comisión. No se envió nada.';

  @override
  String get cross_chain_error_operation_pending =>
      'Una transferencia anterior aún no tiene resultado confirmado. Espera a que se verifique para hacer otra.';

  @override
  String get cross_chain_error_not_available =>
      'Las transferencias entre redes no están disponibles en esta red o para este destino.';

  @override
  String get cross_chain_error_not_connected =>
      'La billetera Liquid aún no está conectada. Espera la sincronización e inténtalo de nuevo.';

  @override
  String get cross_chain_error_unexpected =>
      'Algo salió mal. Inténtalo de nuevo en un momento.';

  @override
  String get cross_chain_phase_awaiting_deposit => 'Esperando el depósito';

  @override
  String get cross_chain_phase_deposit_detected => 'Depósito detectado';

  @override
  String get cross_chain_phase_processing => 'Procesando la conversión';

  @override
  String get cross_chain_phase_sending => 'Enviando al destino';

  @override
  String get cross_chain_phase_completed => 'Completado';

  @override
  String get cross_chain_phase_refunding => 'Reembolso en curso';

  @override
  String get cross_chain_phase_refunded => 'Reembolsado';

  @override
  String get cross_chain_phase_expired => 'Expirado';

  @override
  String get cross_chain_phase_needs_attention => 'Requiere atención';

  @override
  String get cross_chain_phase_failed => 'Falló';

  @override
  String get cross_chain_history_title => 'Transferencia entre redes';

  @override
  String cross_chain_history_to(String network) {
    return 'A $network';
  }

  @override
  String get cross_chain_history_open => 'Ver detalles';

  @override
  String get cross_chain_transfer_title => 'Transferencia entre redes';

  @override
  String cross_chain_transfer_direction_send(String network, String coin) {
    return 'Envío a $network ($coin)';
  }

  @override
  String get cross_chain_transfer_hero_sent => 'Enviaste';

  @override
  String cross_chain_transfer_hero_destination_expected(
    String amount,
    String network,
  ) {
    return 'El destino recibe ~$amount en la red $network';
  }

  @override
  String cross_chain_transfer_hero_destination_received(
    String amount,
    String network,
  ) {
    return 'El destino recibió $amount en la red $network';
  }

  @override
  String get cross_chain_transfer_amount_unknown =>
      'El monto aparece cuando llegue el depósito.';

  @override
  String cross_chain_transfer_created_at(String datetime) {
    return 'Creada el $datetime';
  }

  @override
  String cross_chain_transfer_expires_in(String time) {
    return 'Expira en $time';
  }

  @override
  String get cross_chain_transfer_type => 'Tipo';

  @override
  String get cross_chain_transfer_type_send => 'Envío';

  @override
  String get cross_chain_transfer_network => 'Red';

  @override
  String get cross_chain_transfer_amount_sent => 'Monto enviado';

  @override
  String get cross_chain_transfer_amount_received => 'Monto recibido';

  @override
  String get cross_chain_transfer_amount_expected => 'Monto previsto';

  @override
  String get cross_chain_transfer_network_fee => 'Comisión de red';

  @override
  String get cross_chain_transfer_destination => 'Dirección de destino';

  @override
  String get cross_chain_transfer_deposit_address => 'Dirección de depósito';

  @override
  String get cross_chain_transfer_refund_address => 'Dirección de reembolso';

  @override
  String get cross_chain_transfer_funding_tx => 'Transacción Liquid del envío';

  @override
  String get cross_chain_transfer_deposit_tx => 'Transacción del depósito';

  @override
  String get cross_chain_transfer_settle_tx => 'Transacción de liquidación';

  @override
  String get cross_chain_transfer_refund_tx => 'Transacción del reembolso';

  @override
  String get cross_chain_transfer_note_awaiting_send =>
      'SideShift espera la transacción Liquid del envío. Suele tardar pocos minutos.';

  @override
  String get cross_chain_transfer_note_deposit_detected =>
      'SideShift vio el depósito y espera las confirmaciones de la red.';

  @override
  String get cross_chain_transfer_note_processing =>
      'SideShift está haciendo la conversión.';

  @override
  String cross_chain_transfer_note_sending_send(String coin, String network) {
    return 'El $coin salió de SideShift hacia el destino. Falta la confirmación en la red $network.';
  }

  @override
  String cross_chain_transfer_note_completed_send(String coin, String network) {
    return 'El $coin llegó al destino en la red $network.';
  }

  @override
  String get cross_chain_transfer_note_refunding =>
      'SideShift está devolviendo el depósito a la dirección de reembolso.';

  @override
  String get cross_chain_transfer_note_refunded_send =>
      'El USDT volvió a tu billetera por Liquid.';

  @override
  String get cross_chain_transfer_note_expired =>
      'Ningún depósito llegó a tiempo y no se convirtió nada. No envíes nada a la dirección de depósito.';

  @override
  String get cross_chain_transfer_note_failed =>
      'La transferencia no se creó. No salió nada de tu billetera.';

  @override
  String get cross_chain_transfer_attention_title =>
      'Esta transferencia requiere atención';

  @override
  String get cross_chain_transfer_issue_over_max =>
      'El depósito superó el máximo. SideShift lo revisará y lo convertirá o lo devolverá.';

  @override
  String get cross_chain_transfer_issue_under_min =>
      'El depósito quedó por debajo del mínimo. SideShift lo revisará y lo convertirá o lo devolverá.';

  @override
  String get cross_chain_transfer_issue_incorrect_amount =>
      'El monto depositado es distinto del acordado. SideShift lo revisará y lo convertirá o lo devolverá.';

  @override
  String get cross_chain_transfer_issue_late_deposit =>
      'El depósito llegó después del plazo. SideShift lo revisará y lo convertirá o lo devolverá.';

  @override
  String get cross_chain_transfer_issue_multiple_deposits =>
      'Llegó más de un depósito. SideShift revisará cada uno.';

  @override
  String get cross_chain_transfer_issue_coin_unavailable =>
      'La moneda no está disponible en SideShift por un tiempo. La conversión sigue cuando vuelva.';

  @override
  String get cross_chain_transfer_issue_rate_drift =>
      'La cotización cambió demasiado durante la conversión. SideShift la revisará y convertirá o devolverá el monto.';

  @override
  String get cross_chain_transfer_issue_refund_required =>
      'SideShift necesita una dirección tuya para devolver el depósito.';

  @override
  String get cross_chain_transfer_issue_review =>
      'SideShift está revisando esta transferencia. Si necesitas ayuda, contacta a su soporte.';

  @override
  String get sideshift_refund_reason_over_max =>
      'Motivo: el depósito superó el máximo.';

  @override
  String get sideshift_refund_reason_under_min =>
      'Motivo: el depósito quedó por debajo del mínimo.';

  @override
  String get sideshift_refund_reason_incorrect_amount =>
      'Motivo: el monto depositado es distinto del acordado.';

  @override
  String get sideshift_refund_reason_late_deposit =>
      'Motivo: el depósito llegó después del plazo.';

  @override
  String get sideshift_refund_reason_multiple_deposits =>
      'Motivo: llegó más de un depósito.';

  @override
  String get sideshift_refund_reason_coin_unavailable =>
      'Motivo: la moneda dejó de estar disponible en SideShift.';

  @override
  String get sideshift_refund_reason_rate_drift =>
      'Motivo: la cotización cambió demasiado durante la conversión.';

  @override
  String get sideshift_refund_reason_review =>
      'Motivo: SideShift revisó el depósito y decidió devolverlo.';

  @override
  String get cross_chain_transfer_not_found_title =>
      'Transferencia no encontrada';

  @override
  String get cross_chain_transfer_not_found_message =>
      'Esta transferencia no está en esta billetera.';

  @override
  String get cross_chain_transfer_back_home => 'Volver al inicio';

  @override
  String get sideshift_swap_title => 'Detalles del intercambio';

  @override
  String get sideshift_swap_phase_sending => 'Enviando a tu billetera';

  @override
  String sideshift_swap_hero_expected(String amount) {
    return 'Recibes ~$amount';
  }

  @override
  String sideshift_swap_hero_received(String amount) {
    return 'Recibiste $amount';
  }

  @override
  String sideshift_swap_created_at(String datetime) {
    return 'Creado el $datetime';
  }

  @override
  String get sideshift_swap_receiving_address => 'Tu dirección de recepción';

  @override
  String sideshift_swap_note_awaiting(String wallet) {
    return 'El depósito salió de tu billetera $wallet. SideShift lo verá en cuanto llegue a la red.';
  }

  @override
  String get sideshift_swap_note_deposit_detected_bitcoin =>
      'SideShift vio el depósito y espera su confirmación en la red Bitcoin. Suele tardar de 10 a 60 minutos.';

  @override
  String sideshift_swap_note_sending(String coin, String wallet) {
    return 'SideShift envió el $coin a tu billetera $wallet. Aparece en cuanto la red lo confirme.';
  }

  @override
  String sideshift_swap_note_completed(String coin, String wallet) {
    return 'El $coin llegó a tu billetera $wallet.';
  }

  @override
  String sideshift_swap_note_refunded(String wallet) {
    return 'SideShift devolvió el depósito a tu billetera $wallet.';
  }

  @override
  String get sideshift_swap_note_expired =>
      'SideShift no vio el depósito antes del plazo y no se convirtió nada. Si llega después, SideShift lo revisará y lo convertirá o lo devolverá.';

  @override
  String get sideshift_swap_note_failed =>
      'El intercambio no se creó. No salió nada de tu billetera.';

  @override
  String get sideshift_swap_attention_title =>
      'Este intercambio requiere atención';

  @override
  String get sideshift_swap_issue_review =>
      'SideShift está revisando este intercambio. Si necesitas ayuda, contacta a su soporte.';

  @override
  String get sideshift_swap_not_found_title => 'Intercambio no encontrado';

  @override
  String get sideshift_swap_not_found_message =>
      'Este intercambio no está en esta billetera.';

  @override
  String get cross_chain_continue => 'Continuar';

  @override
  String cross_chain_entry_card_networks(String networks) {
    return '$networks y más';
  }

  @override
  String get cross_chain_send_other_card_title => 'Enviar a otra red';

  @override
  String cross_chain_send_detected(String networks) {
    return 'Esta dirección es de otra red: $networks. Elige la moneda que llegará a ella. De tu billetera sale USDT.';
  }

  @override
  String get cross_chain_send_step_coin_title => '¿Qué moneda ';

  @override
  String get cross_chain_send_step_coin_highlight => 'llegará al destino?';

  @override
  String get cross_chain_send_step_coin_subtitle =>
      'Sale USDT de tu billetera. Si el destino pide USDC, se convierte en el camino.';

  @override
  String get cross_chain_send_step_network_title => '¿En qué red ';

  @override
  String cross_chain_send_step_network_highlight(String coin) {
    return 'llegará el $coin?';
  }

  @override
  String get cross_chain_send_step_network_subtitle =>
      'Elige la misma red de la billetera o el exchange que recibe. En la red equivocada, el dinero puede perderse.';

  @override
  String get cross_chain_send_step_address_title => '¿A qué ';

  @override
  String get cross_chain_send_step_address_highlight => 'dirección enviar?';

  @override
  String cross_chain_send_step_address_subtitle(String coin, String network) {
    return 'Una dirección de $coin en la red $network. Pega, escribe o escanea el código QR.';
  }

  @override
  String get cross_chain_send_step_amount_title => '¿Cuánto ';

  @override
  String get cross_chain_send_step_amount_highlight => 'quieres enviar?';

  @override
  String get cross_chain_send_step_amount_subtitle =>
      'El monto sale en USDT de tu billetera. En la próxima pantalla ves cuánto llega al destino.';

  @override
  String get cross_chain_send_review_leaving => 'Enviando desde tu billetera';

  @override
  String cross_chain_send_review_fee_missing(String sats) {
    return 'Esta es solo la cotización. Para enviar, tu billetera necesita L-BTC para la comisión de la red Liquid: faltan al menos $sats sats.';
  }

  @override
  String get cross_chain_send_review_liquid_fee_missing => 'Falta L-BTC';

  @override
  String cross_chain_send_review_liquid_fee_missing_detail(String sats) {
    return 'Faltan al menos $sats sats';
  }

  @override
  String cross_chain_send_review_arriving(String network) {
    return 'Recepción estimada en el destino, en la red $network';
  }

  @override
  String get cross_chain_common_notes_show => 'Mostrar avisos';

  @override
  String get cross_chain_common_notes_hide => 'Ocultar avisos';

  @override
  String cross_chain_countdown_days(int days, int hours) {
    return '$days d $hours h';
  }

  @override
  String cross_chain_countdown_hours(int hours, int minutes) {
    return '$hours h $minutes min';
  }

  @override
  String cross_chain_countdown_minutes(int minutes, int seconds) {
    return '$minutes min $seconds s';
  }

  @override
  String get company_info_tooltip => 'Quién hace esta operación';

  @override
  String company_info_title(String company) {
    return 'Operación hecha por $company';
  }

  @override
  String get company_info_send_pay_title => 'Tu billetera paga en USDT';

  @override
  String company_info_send_pay_body(String company) {
    return 'El USDT sale de tu billetera, en la red Liquid, a una dirección de $company.';
  }

  @override
  String company_info_send_convert_title(String company) {
    return '$company convierte y envía';
  }

  @override
  String company_info_send_convert_body(String company) {
    return '$company es una empresa independiente de Mooze. Recibe el USDT y paga en la dirección de destino, en la otra red.';
  }

  @override
  String get company_info_pay_title => 'Tu billetera paga';

  @override
  String company_info_pay_body(String company) {
    return 'El monto sale de tu billetera a una dirección de $company.';
  }

  @override
  String company_info_convert_title(String company) {
    return '$company hace el intercambio';
  }

  @override
  String company_info_convert_body(String company) {
    return '$company es una empresa independiente de Mooze. Recibe un activo y paga el otro en una dirección de tu propia billetera.';
  }

  @override
  String company_info_market_title(String company) {
    return '$company ofrece la cotización';
  }

  @override
  String company_info_market_body(String company) {
    return '$company es una empresa independiente de Mooze. El precio del intercambio viene de su mercado.';
  }

  @override
  String get company_info_atomic_title => 'El intercambio ocurre de una vez';

  @override
  String get company_info_atomic_body =>
      'Los dos activos cambian de dueño en la misma transacción de la red Liquid. Si no ocurre, nada sale de tu billetera.';

  @override
  String get company_info_problem_title => 'Si algo sale mal';

  @override
  String company_info_problem_deposit(String company) {
    return 'Habla con el soporte de $company. Indica la transacción y la dirección del depósito, que aparecen en los detalles de la operación.';
  }

  @override
  String company_info_problem_filled(String company) {
    return 'El correo para el soporte de $company ya se abre con los datos de la operación. Cuenta qué pasó y envíalo.';
  }

  @override
  String company_info_problem_txid(String company) {
    return 'Habla con el soporte de $company e indica el ID de la transacción o del pedido, que aparece en los detalles de la operación.';
  }

  @override
  String get company_info_support_page => 'Abrir la página de soporte';

  @override
  String get company_info_hint =>
      'Ningún soporte necesita tu frase de recuperación. Nunca la compartas.';

  @override
  String company_info_contact(String company) {
    return 'Hablar con $company';
  }

  @override
  String company_info_email_copied(String email) {
    return 'No se pudo abrir el correo. Dirección copiada: $email';
  }

  @override
  String explorer_follow_network(String network) {
    return 'Seguir en la red $network';
  }

  @override
  String explorer_follow_waiting(String company) {
    return 'El enlace aparece cuando $company envíe';
  }

  @override
  String explorer_view_deposit(String network) {
    return 'Ver el depósito en la red $network';
  }

  @override
  String explorer_view_refund(String network) {
    return 'Ver el reembolso en la red $network';
  }

  @override
  String get tx_reveal_action => 'Ver con los valores revelados';

  @override
  String get tx_reveal_subtitle =>
      'Quien tenga el enlace ve el valor y el activo';

  @override
  String get tx_reveal_title => '¿Mostrar los valores en el explorador?';

  @override
  String get tx_reveal_message =>
      'En Liquid, el valor y el activo de una transacción quedan ocultos. El enlace que se abrirá muestra los dos, y quien tenga ese enlace también los ve. Compártelo solo con quien pueda saberlo. Tu cambio y el resto de tu saldo siguen ocultos.';

  @override
  String get tx_reveal_confirm => 'Abrir con los valores';
}
