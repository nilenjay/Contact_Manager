import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/core/router/app_routes.dart';
import 'package:contact_manager/core/theme/app_colors.dart';
import 'package:contact_manager/core/theme/app_spacing.dart';
import 'package:contact_manager/core/widgets/app_empty_state.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_form_cubit.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_form_state.dart';
import 'package:contact_manager/features/contacts/presentation/validators/contact_form_validators.dart';

class ContactFormPage extends StatelessWidget {
  const ContactFormPage({super.key, required this.repository, this.contactId});

  final ContactsRepository repository;
  final String? contactId;

  static const double _maxContentWidth = 640;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) =>
          ContactFormCubit(repository, contactId: contactId)..initialize(),
      child: _ContactFormView(isEditMode: contactId != null),
    );
  }
}

class _ContactFormView extends StatefulWidget {
  const _ContactFormView({required this.isEditMode});

  final bool isEditMode;

  @override
  State<_ContactFormView> createState() => _ContactFormViewState();
}

class _ContactFormViewState extends State<_ContactFormView> {
  final _formKey = GlobalKey<FormState>();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();

  bool _didPrefill = false;

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  void _prefillIfNeeded(Contact? contact) {
    if (_didPrefill || contact == null) return;
    _didPrefill = true;
    _firstNameController.text = contact.firstName;
    _lastNameController.text = contact.lastName;
    _emailController.text = contact.email ?? '';
    _phoneController.text = contact.phone ?? '';
  }

  void _submit() {
    final formState = _formKey.currentState;
    if (formState == null || !formState.validate()) return;

    context.read<ContactFormCubit>().save(
      firstName: _firstNameController.text,
      lastName: _lastNameController.text,
      email: _emailController.text,
      phone: _phoneController.text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.isEditMode ? 'Edit contact' : 'Add contact';

    return BlocConsumer<ContactFormCubit, ContactFormState>(
      listener: (context, state) {
        if (state is ContactFormReady) {
          _prefillIfNeeded(state.initialContact);
        } else if (state is ContactFormSuccess) {
          if (context.canPop()) {
            context.pop(true);
          } else {
            context.go(AppRoutes.contacts);
          }
        }
      },
      builder: (context, state) {
        return Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 600;
                final horizontalPadding = isWide
                    ? AppSpacing.xxl
                    : AppSpacing.lg;
                final cardPadding = EdgeInsets.symmetric(
                  horizontal: horizontalPadding,
                  vertical: isWide ? AppSpacing.huge * 1.5 : AppSpacing.huge,
                );

                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    AppSpacing.xxl,
                    horizontalPadding,
                    AppSpacing.xxxl,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: ContactFormPage._maxContentWidth,
                      ),
                      child: switch (state) {
                        ContactFormInitial() || ContactFormLoading() =>
                          _FormLoadingCard(padding: cardPadding),
                        ContactFormNotFound() => _FormNotFoundCard(
                          padding: cardPadding,
                        ),
                        ContactFormLoadError(:final failure) =>
                          _FormLoadErrorCard(
                            failure: failure,
                            padding: cardPadding,
                          ),
                        ContactFormReady() => _buildFormCard(
                          context,
                          state,
                          isWide: isWide,
                        ),
                        ContactFormSuccess() => _FormLoadingCard(
                          padding: cardPadding,
                        ),
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildFormCard(
    BuildContext context,
    ContactFormReady state, {
    required bool isWide,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final saveFailure = state.saveFailure;

    return Card(
      child: Padding(
        padding: EdgeInsets.all(isWide ? AppSpacing.xxl : AppSpacing.lg),
        child: Form(
          key: _formKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (saveFailure != null) ...[
                Material(
                  color: colorScheme.errorContainer,
                  borderRadius: const BorderRadius.all(
                    Radius.circular(AppRadius.md),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.md,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: colorScheme.onErrorContainer,
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Text(
                            saveFailure.message,
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              Text('First name', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xs),
              TextFormField(
                controller: _firstNameController,
                enabled: !state.isSaving,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(hintText: 'Enter first name'),
                validator: ContactFormValidators.validateFirstName,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('Last name (optional)', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xs),
              TextFormField(
                controller: _lastNameController,
                enabled: !state.isSaving,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(hintText: 'Enter last name'),
                validator: ContactFormValidators.validateLastName,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('Email', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xs),
              TextFormField(
                controller: _emailController,
                enabled: !state.isSaving,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(hintText: 'name@example.com'),
                validator: ContactFormValidators.validateEmail,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('Phone', style: textTheme.labelLarge),
              const SizedBox(height: AppSpacing.xs),
              TextFormField(
                controller: _phoneController,
                enabled: !state.isSaving,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) {
                  if (!state.isSaving) _submit();
                },
                decoration: const InputDecoration(hintText: '+1 555 0100'),
                validator: ContactFormValidators.validatePhone,
              ),
              const SizedBox(height: AppSpacing.xxl),
              FilledButton(
                onPressed: state.isSaving ? null : _submit,
                child: state.isSaving
                    ? const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: AppSpacing.sm),
                          Text('Saving...'),
                        ],
                      )
                    : const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormLoadingCard extends StatelessWidget {
  const _FormLoadingCard({required this.padding});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Loading contact...',
              style: textTheme.bodyMedium?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FormNotFoundCard extends StatelessWidget {
  const _FormNotFoundCard({required this.padding});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppEmptyState(
              icon: Icons.person_off_rounded,
              title: 'Contact not found',
              message:
                  'This contact could not be found in your saved contacts.',
            ),
            const SizedBox(height: AppSpacing.xl),
            OutlinedButton.icon(
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go(AppRoutes.contacts);
                }
              },
              icon: const Icon(Icons.arrow_back_rounded),
              label: const Text('Back to contacts'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FormLoadErrorCard extends StatelessWidget {
  const _FormLoadErrorCard({required this.failure, required this.padding});

  final Failure failure;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppEmptyState(
              icon: Icons.error_outline_rounded,
              title: "Couldn't load contact",
              message: failure.message,
            ),
            const SizedBox(height: AppSpacing.xl),
            FilledButton.icon(
              onPressed: () => context.read<ContactFormCubit>().retryLoad(),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}
