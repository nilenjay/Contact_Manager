abstract final class ContactFormValidators {
  static final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  static final RegExp _allowedPhoneChars = RegExp(r'^[+\d\s().-]+$');
  static final RegExp _nonDigit = RegExp(r'\D');

  static String? validateFirstName(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'First name is required.';
    }
    return null;
  }

  static String? validateLastName(String? value) => null;

  static String? validateEmail(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Email is required.';
    }
    if (!_emailPattern.hasMatch(trimmed)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  static String? validatePhone(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Phone number is required.';
    }
    if (!_allowedPhoneChars.hasMatch(trimmed)) {
      return 'Enter a valid phone number.';
    }
    final digits = trimmed.replaceAll(_nonDigit, '');
    if (digits.length < 7) {
      return 'Enter a valid phone number.';
    }
    return null;
  }
}
