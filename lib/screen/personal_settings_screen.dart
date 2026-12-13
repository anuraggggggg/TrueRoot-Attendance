import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/provider/employee_provider.dart';
import 'package:trueroot_attendance/widget/app_loading.dart';

class PersonalSettingsScreen extends StatefulWidget {
  const PersonalSettingsScreen({super.key});

  @override
  State<PersonalSettingsScreen> createState() => _PersonalSettingsScreenState();
}

class _PersonalSettingsScreenState extends State<PersonalSettingsScreen> {
  final _profileKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _addressController = TextEditingController();

  String? _employeeId;
  String? _imageUrl;
  bool _loading = true;
  bool _savingProfile = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadProfile());
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final provider = context.read<EmployeeProvider>();
    final response = await provider.fetchCurrentEmployee();
    if (!mounted) return;
    final profile = _settingsMap(response?.data);
    if (profile.isEmpty) {
      setState(() {
        _loading = false;
        _loadError = provider.error ?? 'Unable to load your profile.';
      });
      return;
    }
    setState(() {
      _employeeId = _settingText(profile, const ['id', 'employeeId']);
      _nameController.text = _settingText(profile, const ['fullName', 'name']);
      _emailController.text = _settingText(profile, const ['email']);
      _phoneController.text = _settingText(profile, const ['phone', 'mobile']);
      _addressController.text = _settingText(profile, const ['address']);
      _imageUrl = _settingText(profile, const ['image', 'imageUrl']);
      _loading = false;
    });
  }

  Future<void> _saveProfile() async {
    FocusScope.of(context).unfocus();
    if (!_profileKey.currentState!.validate() || _employeeId == null) return;
    setState(() => _savingProfile = true);
    final provider = context.read<EmployeeProvider>();
    final response = await provider.updateEmployee(
      employeeId: _employeeId!,
      body: {
        'fullName': _nameController.text.trim(),
        'phone': _phoneController.text.trim(),
        'address': _addressController.text.trim(),
      },
    );
    if (!mounted) return;
    setState(() => _savingProfile = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          response != null
              ? 'Profile updated successfully.'
              : (provider.error ?? 'Unable to update profile.'),
        ),
        backgroundColor: response != null
            ? AppColors.success
            : AppColors.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          'Edit Profile',
          style: GoogleFonts.inter(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: SafeArea(
        child: _loading
            ? const SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: AppListSkeleton(itemCount: 3, itemHeight: 160),
              )
            : _loadError != null
            ? _SettingsError(message: _loadError!, onRetry: _loadProfile)
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Form(
                    key: _profileKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 36,
                              backgroundColor: AppColors.primaryLight,
                              backgroundImage:
                                  _imageUrl != null &&
                                      _imageUrl!.trim().isNotEmpty
                                  ? NetworkImage(_imageUrl!)
                                  : null,
                              child:
                                  _imageUrl == null ||
                                      _imageUrl!.trim().isEmpty
                                  ? Text(
                                      _initials(_nameController.text),
                                      style: GoogleFonts.inter(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryDark,
                                      ),
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                'Update your personal contact details.',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        _SettingsField(
                          controller: _nameController,
                          label: 'Full Name',
                          validator: _required,
                        ),
                        const SizedBox(height: 14),
                        _SettingsField(
                          controller: _emailController,
                          label: 'Email (Read-only)',
                          enabled: false,
                        ),
                        const SizedBox(height: 14),
                        _SettingsField(
                          controller: _phoneController,
                          label: 'Contact Phone',
                          keyboardType: TextInputType.phone,
                          validator: _required,
                        ),
                        const SizedBox(height: 14),
                        _SettingsField(
                          controller: _addressController,
                          label: 'Residential Address',
                          maxLines: 3,
                          validator: _required,
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _savingProfile ? null : _saveProfile,
                            style: AppTheme.ctaElevatedButtonStyle.copyWith(
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(vertical: 15),
                              ),
                              shape: WidgetStatePropertyAll(
                                RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(11),
                                ),
                              ),
                            ),
                            child: _savingProfile
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppColors.white,
                                    ),
                                  )
                                : const Text(
                                    'Save Profile',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _SettingsField extends StatelessWidget {
  const _SettingsField({
    required this.controller,
    required this.label,
    this.enabled = true,
    this.maxLines = 1,
    this.keyboardType,
    this.validator,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final int maxLines;
  final TextInputType? keyboardType;
  final String? Function(String?)? validator;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      enabled: enabled,
      maxLines: maxLines,
      keyboardType: keyboardType,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: enabled ? AppColors.surface : AppColors.surfaceMuted,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: AppColors.border),
        ),
      ),
    );
  }
}

class _SettingsError extends StatelessWidget {
  const _SettingsError({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 42),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

Map<String, dynamic> _settingsMap(Object? source) {
  if (source is! Map) return const {};
  final map = Map<String, dynamic>.from(source);
  if (map['data'] is Map) {
    return Map<String, dynamic>.from(map['data'] as Map);
  }
  return map;
}

String _settingText(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key];
    if (value != null && value.toString().trim().isNotEmpty) {
      return value.toString().trim();
    }
  }
  return '';
}

String? _required(String? value) =>
    (value ?? '').trim().isEmpty ? 'This field is required.' : null;

String _initials(String value) {
  final words = value
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return '--';
  return words.take(2).map((word) => word[0].toUpperCase()).join();
}
