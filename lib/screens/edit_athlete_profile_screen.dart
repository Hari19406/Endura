// lib/screens/edit_athlete_profile_screen.dart
//
// Form for the public social identity fields on `profiles`. Coaching config
// (vDOT, plan, training days) is edited elsewhere and untouched here.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../data/countries.dart';
import '../models/athlete_profile.dart';
import '../services/location_service.dart';
import '../services/profile_service.dart';
import '../services/user_name_service.dart';
import '../theme/app_colors.dart';
import '../utils/image_compress.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/glass_surface.dart';

class EditAthleteProfileScreen extends StatefulWidget {
  final AthleteProfile profile;
  const EditAthleteProfileScreen({super.key, required this.profile});

  @override
  State<EditAthleteProfileScreen> createState() =>
      _EditAthleteProfileScreenState();
}

class _EditAthleteProfileScreenState extends State<EditAthleteProfileScreen> {
  late final TextEditingController _displayName;
  late final TextEditingController _bio;
  late final TextEditingController _city;
  late final TextEditingController _country;
  late bool _isPublic;

  bool _saving = false;
  String? _error;

  String? _avatarUrl;
  Uint8List? _avatarPreview; // freshly picked, not yet on the profile object
  bool _avatarBusy = false;

  bool _locating = false;
  bool _locationFilled = false;

  @override
  void initState() {
    super.initState();
    final p = widget.profile;
    _displayName = TextEditingController(text: p.displayName ?? '');
    _bio = TextEditingController(text: p.bio ?? '');
    _city = TextEditingController(text: p.city ?? '');
    _country = TextEditingController(text: p.country ?? '');
    _isPublic = p.isPublic;
    _avatarUrl = p.avatarUrl;
  }

  Future<void> _pickAvatar() async {
    if (_avatarBusy) return;
    try {
      final c = context.colors;
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 90,
      );
      if (picked == null) return;

      final cropped = await ImageCropper().cropImage(
        sourcePath: picked.path,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop Profile Photo',
            toolbarColor: c.chartAccent, // Endura blue
            toolbarWidgetColor: c.onAccent,
            cropFrameColor: c.chartAccent,
            cropGridColor: c.textPrimary.withValues(alpha: 0.24),
            activeControlsWidgetColor: c.chartAccent,
            backgroundColor: c.background,
            initAspectRatio: CropAspectRatioPreset.square,
            lockAspectRatio: true,
            cropStyle: CropStyle.circle,
          ),
          IOSUiSettings(
            title: 'Crop Profile Photo',
            aspectRatioLockEnabled: true,
            resetAspectRatioEnabled: false,
            cropStyle: CropStyle.circle,
          ),
        ],
      );
      if (cropped == null || !mounted) return;

      setState(() => _avatarBusy = true);
      final raw = await File(cropped.path).readAsBytes();
      final jpeg = AvatarCompressor.toAvatarJpeg(raw);
      if (!mounted) return;
      if (jpeg == null) {
        setState(() {
          _avatarBusy = false;
          _error = 'That image could not be processed.';
        });
        return;
      }
      final url = await ProfileService.instance.uploadAvatar(jpeg);
      if (!mounted) return;
      setState(() {
        _avatarBusy = false;
        if (url != null) {
          _avatarUrl = url;
          _avatarPreview = jpeg;
        } else {
          _error = 'Avatar upload failed. Try again.';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _avatarBusy = false;
          _error = 'Could not open the image picker.';
        });
      }
    }
  }

  /// Fills city + country from the device location — only on this explicit
  /// tap (the profile is public), and only the two names are kept.
  Future<void> _useMyLocation() async {
    if (_locating) return;
    HapticFeedback.lightImpact();
    setState(() => _locating = true);
    final here = await LocationService.getCurrentCityAndCountry();
    if (!mounted) return;
    if (here == null) {
      setState(() => _locating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Couldn't get your location. Turn on location and try again.",
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final country = findCountry(here.countryCode) ?? findCountry(here.country);
    setState(() {
      _locating = false;
      _locationFilled = true;
      if (here.city != null) _city.text = here.city!;
      final name = country?.name ?? here.country;
      if (name != null) _country.text = name;
    });
  }

  Future<void> _pickCountry() async {
    HapticFeedback.selectionClick();
    final picked = await showGlassBottomSheet<Country>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CountryPickerSheet(selected: findCountry(_country.text)),
    );
    if (picked != null && mounted) {
      setState(() => _country.text = picked.name);
    }
  }

  @override
  void dispose() {
    _displayName.dispose();
    _bio.dispose();
    _city.dispose();
    _country.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });

    String? nullIfBlank(String s) => s.trim().isEmpty ? null : s.trim();

    final updated = widget.profile.copyWith(
      displayName: nullIfBlank(_displayName.text),
      bio: nullIfBlank(_bio.text),
      city: nullIfBlank(_city.text),
      country: nullIfBlank(_country.text),
      isPublic: _isPublic,
      avatarUrl: _avatarUrl,
    );

    final ok = await ProfileService.instance.updateAthleteFields(updated);
    if (!mounted) return;
    if (ok) {
      // Home greeting / paywall / welcome follow the saved name immediately.
      UserNameService.set(updated.displayName);
      Navigator.pop(context, updated);
    } else {
      setState(() {
        _saving = false;
        _error = 'Could not save. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Edit Profile',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
            fontSize: 18,
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    'Save',
                    style: TextStyle(
                      color: c.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.danger.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _error!,
                style: TextStyle(color: c.danger, fontSize: 13),
              ),
            ),
            const SizedBox(height: 16),
          ],
          Center(child: _avatarPicker(context)),
          const SizedBox(height: 24),
          _field(context, 'Display name', _displayName, maxLength: 40),
          _field(
            context,
            'Bio (optional)',
            _bio,
            maxLength: 160,
            maxLines: 3,
            hint: 'Tell other runners a bit about yourself',
          ),
          _locationButton(context),
          _field(
            context,
            'City (optional)',
            _city,
            maxLength: 60,
            hint: 'Shown under your name to tell runners apart',
          ),
          _countryField(context),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _isPublic,
            onChanged: (v) => setState(() => _isPublic = v),
            title: Text(
              'Public profile',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
            subtitle: Text(
              'When off, only you can see your profile, stats and gear.',
              style: TextStyle(fontSize: 12, color: c.textTertiary),
            ),
            activeThumbColor: c.accent,
          ),
        ],
      ),
    );
  }

  Widget _avatarPicker(BuildContext context) {
    final c = context.colors;
    ImageProvider? image;
    if (_avatarPreview != null) {
      image = MemoryImage(_avatarPreview!);
    } else if (_avatarUrl != null && _avatarUrl!.isNotEmpty) {
      image = NetworkImage(_avatarUrl!);
    }
    return GestureDetector(
      onTap: _avatarBusy ? null : _pickAvatar,
      child: Stack(
        alignment: Alignment.bottomRight,
        children: [
          CircleAvatar(
            radius: 44,
            backgroundColor: c.surfaceAlt,
            backgroundImage: image,
            child: image == null
                ? Icon(PhosphorIconsRegular.user, size: 40, color: c.textTertiary)
                : null,
          ),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: c.accent,
              shape: BoxShape.circle,
              border: Border.all(color: c.background, width: 2),
            ),
            child: _avatarBusy
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(c.onAccent),
                    ),
                  )
                : Icon(PhosphorIconsRegular.camera, size: 14, color: c.onAccent),
          ),
        ],
      ),
    );
  }

  Widget _label(AppColors c, String text) => Text(
    text.toUpperCase(),
    style: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: c.textTertiary,
      letterSpacing: 1.2,
    ),
  );

  Widget _locationButton(BuildContext context) {
    final c = context.colors;
    final done = _locationFilled && !_locating;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(c, 'Location (optional)'),
          const SizedBox(height: 8),
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: const Key('use-my-location'),
              onTap: _locating ? null : _useMyLocation,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: done ? c.border : c.chartAccent),
                ),
                child: Row(
                  children: [
                    if (_locating)
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.chartAccent,
                        ),
                      )
                    else
                      Icon(
                        done
                            ? PhosphorIconsRegular.checkCircle
                            : PhosphorIconsRegular.crosshair,
                        size: 18,
                        color: done ? c.success : c.chartAccent,
                      ),
                    const SizedBox(width: 10),
                    Text(
                      _locating
                          ? 'Finding your city…'
                          : done
                          ? 'Filled from your location'
                          : 'Use my location',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: done ? c.textSecondary : c.chartAccent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Only your city and country are saved, never your exact location.',
            style: TextStyle(fontSize: 11.5, color: c.textFaint),
          ),
        ],
      ),
    );
  }

  Widget _countryField(BuildContext context) {
    final c = context.colors;
    final text = _country.text.trim();
    final match = findCountry(text);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(c, 'Country (optional)'),
          const SizedBox(height: 8),
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: const Key('country-field'),
              onTap: _pickCountry,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border),
                ),
                child: Row(
                  children: [
                    if (match != null) ...[
                      Text(match.flag, style: const TextStyle(fontSize: 18)),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Text(
                        match?.name ?? (text.isEmpty ? 'Select country' : text),
                        style: TextStyle(
                          fontSize: 15,
                          color: text.isEmpty ? c.textFaint : c.textPrimary,
                        ),
                      ),
                    ),
                    Icon(
                      PhosphorIconsRegular.caretDown,
                      size: 18,
                      color: c.textTertiary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }


  Widget _field(
    BuildContext context,
    String label,
    TextEditingController controller, {
    int? maxLength,
    int maxLines = 1,
    String? hint,
  }) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: c.textTertiary,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            maxLength: maxLength,
            maxLines: maxLines,
            style: TextStyle(color: c.textPrimary, fontSize: 15),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: c.textFaint, fontSize: 13),
              counterText: '',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.accent),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Searchable country list for Edit Profile. Pops the picked [Country].
class _CountryPickerSheet extends StatefulWidget {
  final Country? selected;
  const _CountryPickerSheet({this.selected});

  @override
  State<_CountryPickerSheet> createState() => _CountryPickerSheetState();
}

class _CountryPickerSheetState extends State<_CountryPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final q = _query.trim().toLowerCase();
    final list = q.isEmpty
        ? kCountries
        : kCountries
              .where(
                (x) =>
                    x.name.toLowerCase().contains(q) ||
                    x.code.toLowerCase() == q,
              )
              .toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.75,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: TextField(
              key: const Key('country-search'),
              onChanged: (v) => setState(() => _query = v),
              style: TextStyle(color: c.textPrimary, fontSize: 15),
              decoration: InputDecoration(
                hintText: 'Search countries',
                hintStyle: TextStyle(color: c.textFaint, fontSize: 14),
                prefixIcon: Icon(
                  PhosphorIconsRegular.magnifyingGlass,
                  size: 18,
                  color: c.textTertiary,
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: c.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: c.accent),
                ),
              ),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Text(
                      'No matching country',
                      style: TextStyle(color: c.textTertiary, fontSize: 14),
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                    ),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final country = list[i];
                      final selected = country.code == widget.selected?.code;
                      return ListTile(
                        leading: Text(
                          country.flag,
                          style: const TextStyle(fontSize: 22),
                        ),
                        title: Text(
                          country.name,
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 15,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                        trailing: selected
                            ? Icon(
                                PhosphorIconsRegular.check,
                                color: c.chartAccent,
                                size: 18,
                              )
                            : null,
                        onTap: () => Navigator.of(context).pop(country),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
