import 'package:flutter/material.dart';
import 'package:piggybank/components/amount_input_field.dart';
import 'package:piggybank/components/wallet_icon_square.dart';
import 'package:piggybank/helpers/amount-input-utils.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/helpers/refund-utility-functions.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/wallets/wallet-picker-page.dart';

/// Creates a refund/payback movement linked to an existing record.
///
/// The original record is never changed: the refund keeps its category and
/// lands in the chosen destination wallet with the opposite cash-flow sign.
class RefundRecordPage extends StatefulWidget {
  final Record originalRecord;
  final DatabaseInterface? database;

  const RefundRecordPage({Key? key, required this.originalRecord, this.database})
      : super(key: key);

  @override
  State<RefundRecordPage> createState() => _RefundRecordPageState();
}

class _RefundRecordPageState extends State<RefundRecordPage> {
  DatabaseInterface get _database => widget.database ?? ServiceConfig.database;

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  DateTime _selectedDate = DateTime.now();
  Wallet? _selectedWallet;
  List<Wallet> _wallets = const [];
  Map<int, String?> _walletCurrencyMap = const {};
  double _remainingDefault = 0;
  bool _loading = true;
  bool _saving = false;
  bool _amountTouched = false;

  int? get _profileId =>
      widget.originalRecord.profileId ?? ProfileService.instance.activeProfileId;

  String? _walletCurrency(Wallet? wallet) {
    if (wallet == null) return null;
    if (wallet.currency != null && wallet.currency!.isNotEmpty) {
      return wallet.currency;
    }
    return getDefaultCurrency();
  }

  double _remainingInWalletCurrency(Wallet? wallet) =>
      convertDefaultAmountToCurrency(
        _remainingDefault,
        _walletCurrency(wallet),
      );

  String _formatMagnitude(double value) {
    final magnitude = value.abs();
    return magnitude % 1 == 0
        ? magnitude.toInt().toString()
        : magnitude.toString().replaceAll('.', getDecimalSeparator());
  }

  void _setAmountToRemaining() {
    final text = _formatMagnitude(_remainingInWalletCurrency(_selectedWallet));
    _amountController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _amountTouched = false;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final profileId = _profileId;
    final allRecords = await _database.getAllRecords(profileId: profileId);
    final wallets = ServiceConfig.walletsEnabled
        ? await _database.getAllWallets(profileId: profileId)
        : <Wallet>[];
    final walletMap = buildWalletCurrencyMap(wallets);
    final remaining = remainingRefundableInDefaultCurrency(
      widget.originalRecord,
      allRecords,
      walletMap,
    );
    Wallet? selected;
    final originalWalletId = widget.originalRecord.walletId;
    if (originalWalletId != null) {
      for (final wallet in wallets) {
        if (wallet.id == originalWalletId) {
          selected = wallet;
          break;
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _wallets = wallets
          .where((wallet) => !wallet.isArchived)
          .toList(growable: false);
      _walletCurrencyMap = walletMap;
      _remainingDefault = remaining;
      _selectedWallet = selected;
      _loading = false;
    });
    _setAmountToRemaining();
  }

  Future<void> _pickWallet() async {
    if (!ServiceConfig.walletsEnabled || _wallets.isEmpty) return;
    final selected = await Navigator.push<Wallet>(
      context,
      MaterialPageRoute(
        builder: (_) => WalletPickerPage(
          showHiddenWallets: true,
          initiallySelected:
              _selectedWallet != null ? [_selectedWallet!] : const [],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _selectedWallet = selected;
    });
    if (!_amountTouched) _setAmountToRemaining();
  }

  Future<void> _pickDate() async {
    FocusScope.of(context).unfocus();
    final result = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(1970),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (result != null && mounted) {
      setState(() => _selectedDate = result);
    }
  }

  String? _validateAmount(String? text) {
    if (text == null || text.trim().isEmpty) {
      return "Please enter a value".i18n;
    }
    final parsed = tryParseCurrencyString(text);
    if (parsed == null) {
      return amountFormatErrorMessage(
        decimalDigits: resolveDecimalDigits(null,
            currencyCode: _walletCurrency(_selectedWallet)),
      );
    }
    final amount = parsed.abs();
    if (amount <= 0) return "Please enter a positive amount.".i18n;
    final amountDefault = convertCurrencyAmountToDefault(
      amount,
      _walletCurrency(_selectedWallet),
    );
    if (amountDefault > _remainingDefault + 1e-6) {
      return "Refund amount exceeds remaining amount".i18n;
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final entered = tryParseCurrencyString(_amountController.text)?.abs();
    if (entered == null || entered <= 0) return;

    setState(() => _saving = true);
    try {
      final profileId = _profileId;
      final allRecords = await _database.getAllRecords(profileId: profileId);
      final remaining = remainingRefundableInDefaultCurrency(
        widget.originalRecord,
        allRecords,
        _walletCurrencyMap,
      );
      final enteredDefault = convertCurrencyAmountToDefault(
        entered,
        _walletCurrency(_selectedWallet),
      );
      if (enteredDefault > remaining + 1e-6) {
        if (!mounted) return;
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Refund amount exceeds remaining amount".i18n),
          ),
        );
        return;
      }

      final original = widget.originalRecord;
      final localDate = DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day,
      );
      final record = Record(
        refundSignFor(original) * entered,
        original.title,
        original.category,
        localDate.toUtc(),
        description: original.description,
        tags: Set<String>.from(original.tags),
        timeZoneName: ServiceConfig.localTimezone,
        walletId: _selectedWallet?.id ?? original.walletId,
        profileId: profileId,
        refundOfRecordId: original.id,
      );
      await _database.addRecord(record);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildWalletRow() {
    if (!ServiceConfig.walletsEnabled || _wallets.isEmpty) {
      return const SizedBox.shrink();
    }
    final wallet = _selectedWallet;
    return InkWell(
      onTap: _pickWallet,
      child: Semantics(
        identifier: 'refund-wallet-field',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              if (wallet != null)
                WalletIconSquare(
                  iconEmoji: wallet.iconEmoji,
                  iconDataFromDefaultIconSet: wallet.icon,
                  backgroundColor: wallet.color,
                  size: 40,
                )
              else
                const Icon(Icons.account_balance_wallet_outlined, size: 40),
              const SizedBox(width: 20),
              Expanded(
                child: Text(
                  wallet?.name ?? "Select wallet".i18n,
                  style: TextStyle(
                    fontSize: 18,
                    color: wallet != null
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant
                            .withValues(alpha: 0.5),
                  ),
                ),
              ),
              Icon(Icons.chevron_right,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final original = widget.originalRecord;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
        foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
        title: Text("Create refund".i18n),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  Container(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (original.category != null)
                              Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: original.category!.color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                original.category?.name ??
                                    original.title ??
                                    '',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Semantics(
                          identifier: 'refund-amount-field',
                          child: AmountInputField(
                            controller: _amountController,
                            labelText: "Amount".i18n,
                            suffixText: _walletCurrency(_selectedWallet),
                            currencyCode: _walletCurrency(_selectedWallet),
                            autofocus: true,
                            validator: _validateAmount,
                            onChanged: (_) => _amountTouched = true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Semantics(
                    identifier: 'refund-date-field',
                    child: InkWell(
                      onTap: _pickDate,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 14),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 40,
                              child: Icon(Icons.calendar_today),
                            ),
                            const SizedBox(width: 20),
                            Text(
                              getDateStr(_selectedDate, shortYear: true),
                              style: const TextStyle(fontSize: 18),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  _buildWalletRow(),
                ],
              ),
            ),
      floatingActionButton: _loading
          ? null
          : FloatingActionButton(
              heroTag: null,
              onPressed: _saving ? null : _save,
              tooltip: "Save".i18n,
              child: Semantics(
                identifier: 'refund-save-button',
                child: const Icon(Icons.save),
              ),
            ),
    );
  }
}
