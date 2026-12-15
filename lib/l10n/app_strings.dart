enum AppLang { si, en }

class AppStrings {
  final AppLang lang;
  const AppStrings(this.lang);

  bool get isSi => lang == AppLang.si;

  String get brandSi => 'කූල්ස් ස්පොට්';
  String get brandEn => 'Cools Spot';
  String get brand => isSi ? brandSi : brandEn;
  String get brandBoth => '$brandSi / $brandEn';

  String get posSubtitle => isSi ? 'විකුණුම් පද්ධතිය (POS)' : 'Point of Sale (POS)';
  String get language => isSi ? 'භාෂාව' : 'Language';
  String get sinhala => 'සිංහල';
  String get english => 'English';

  String get sell => isSi ? 'විකුණන්න' : 'Sell';
  String get receive => isSi ? 'බඩු ලැබුණා' : 'Receive stock';
  String get stock => isSi ? 'තොගය' : 'Stock';
  String get countStock => isSi ? 'ගණන් බලන්න' : 'Count';
  String get reports => isSi ? 'වාර්තා' : 'Reports';
  String get settings => isSi ? 'සැකසුම්' : 'Settings';
  String get logout => isSi ? 'ඉවත් වන්න' : 'Sign out';

  // Short bottom-nav labels (avoid overflow)
  String get navHome => isSi ? 'මුල' : 'Home';
  String get navSell => isSi ? 'විකුණුම්' : 'Sell';
  String get navStock => isSi ? 'තොගය' : 'Stock';
  String get navProducts => isSi ? 'භාණ්ඩ' : 'Items';
  String get navReports => isSi ? 'වාර්තා' : 'Reports';
  String get navSettings => isSi ? 'සැකසුම්' : 'More';

  String get stockItems => isSi ? 'තොග අයිතම' : 'Stock items';
  String get sellableProducts => isSi ? 'විකුණුම් භාණ්ඩ' : 'Selling items';
  String get newSellingItem => isSi ? 'නව විකුණුම් භාණ්ඩයක්' : 'New selling item';
  String get newStockItem => isSi ? 'නව තොග අයිතමයක්' : 'New stock item';
  String get chooseStock => isSi ? 'තොගයෙන් තෝරන්න' : 'Choose from stock';
  String get perSale => isSi ? 'එකක් විකිණීමට අවශ්‍ය දේ' : 'Stock used for one sale';
  String get selectStockFirst => isSi
      ? 'අවම වශයෙන් එක් තොග අයිතමයක් තෝරන්න.'
      : 'Choose at least one stock item.';
  String get itemName => isSi ? 'භාණ්ඩයේ නම' : 'Item name';
  String get checkPrice => isSi
      ? 'නිවැරදි මිලක් ඇතුළත් කරන්න.'
      : 'Enter a price greater than zero, with up to two decimal places.';
  String get chooseAtSale => isSi ? 'විකුණන විට රසය තෝරන්න' : 'Choose flavour at sale';
  String get needsRecipe => isSi ? 'අවශ්‍ය දේ තෝරන්න' : 'Needs a recipe';
  String get inactive => isSi ? 'අක්‍රියයි' : 'Inactive';
  String get searchStock => isSi ? 'තොග අයිතම සොයන්න' : 'Search stock items';
  String get tryAgain => isSi ? 'නැවත උත්සාහ කරන්න' : 'Try again';
  String canMake(int qty) => isSi ? '$qty ක් සෑදිය හැක' : 'Can make $qty';
  String stockAvailable(String amount) =>
      isSi ? '$amount ඇත' : '$amount available';

  String categoryName(String key) => switch (key) {
    'ice_cream' => isSi ? 'අයිස්ක්‍රීම්' : 'Ice cream',
    'juice' => isSi ? 'යුෂ' : 'Juice',
    'toffee' => isSi ? 'රසකැවිලි' : 'Sweets',
    'short_eat' => isSi ? 'කෙටි කෑම' : 'Snacks',
    'drinks' => isSi ? 'බීම' : 'Drinks',
    'toppings' => isSi ? 'සැරසිලි' : 'Toppings',
    'packaging' => isSi ? 'ඇසුරුම්' : 'Packaging',
    'fruit' => isSi ? 'පලතුරු' : 'Fruit',
    'dairy' => isSi ? 'කිරි නිෂ්පාදන' : 'Dairy',
    'ingredient' => isSi ? 'අමුද්‍රව්‍ය' : 'Ingredients',
    'other' => isSi ? 'වෙනත්' : 'Other',
    _ => key.replaceAll('_', ' '),
  };
  String get recipe => isSi ? 'වට්ටෝරුව' : 'Recipe';
  String get variants => isSi ? 'විකල්ප' : 'Variants';
  String get pickVariant => isSi ? 'විකල්පය තෝරන්න' : 'Pick variant';
  String get saveRecipe => isSi ? 'වට්ටෝරුව සුරකින්න' : 'Save recipe';
  String get addIngredient => isSi ? 'අමුද්‍රව්‍ය එකතු කරන්න' : 'Add ingredient';
  String get wastage => isSi ? 'නාස්තිය' : 'Wastage';
  String get expiryAlert => isSi ? 'කල් ඉකුත් අනතුරු ඇඟවීම' : 'Expiry alert';
  String get expiringSoon => isSi ? 'ළඟදී කල් ඉකුත්' : 'Expiring soon';
  String get expired => isSi ? 'කල් ඉකුත්' : 'Expired';
  String get lowStock => isSi ? 'අඩු තොගය' : 'Low stock';
  String get inventoryDashboard => isSi ? 'තොග දසුන' : 'Inventory';
  String get insufficientStock => isSi ? 'තොගය ප්‍රමාණවත් නැත' : 'Insufficient stock';
  String get reasonDamaged => isSi ? 'හානි' : 'Damaged';
  String get reasonExpired => isSi ? 'කල් ඉකුත්' : 'Expired';
  String get reasonDropped => isSi ? 'වැටුණා' : 'Dropped';
  String get reasonExtraUsage => isSi ? 'අමතර භාවිතය' : 'Extra usage';
  String get reasonInternal => isSi ? 'අභ්‍යන්තර' : 'Internal';
  String get reasonCorrection => isSi ? 'නිවැරදි කිරීම' : 'Correction';

  String get ownerTitle => isSi ? 'හිමිකරු — කූල්ස් ස්පොට්' : 'Owner — Cools Spot';
  String get cashierTitle => isSi ? 'කැෂියර් — විකුණන්න' : 'Cashier — Sell';
  String get enterPin => isSi ? 'PIN ඇතුල් කරන්න' : 'Enter PIN';

  String get demoHint => isSi
      ? 'ඩෙමෝ: හිමිකරු 1234 / කැෂියර් 0000'
      : 'Demo: owner 1234 / cashier 0000';

  String welcome(String name) =>
      isSi ? 'ආයුබෝවන් $name' : 'Welcome $name';

  String get noPrice => isSi ? 'මිල නැත' : 'No price';
  String get pickFlavour => isSi ? 'රසය තෝරන්න' : 'Choose flavour';
  String get vanilla => isSi ? 'වැනිලා' : 'Vanilla';
  String get chocolate => isSi ? 'චොකලට්' : 'Chocolate';
  String get noShift => isSi ? 'ශිෆ්ට් නැත' : 'No open shift';
  String get emptyCart => isSi ? 'කරත්තය හිස්ය' : 'Cart is empty';
  String saleOk(String bill) =>
      isSi ? 'විකුණුම් සාර්ථකයි — $bill' : 'Sale complete — $bill';
  String get receipt => isSi ? 'රිසිට්' : 'Receipt';
  String billLine(String bill, String total) =>
      isSi ? 'බිල් $bill\nමුළු: $total' : 'Bill $bill\nTotal: $total';
  String get close => isSi ? 'වසන්න' : 'Close';
  String get pdfPreview => isSi ? 'PDF පෙරදසුන' : 'PDF preview';
  String cartLabel(int n, String total) =>
      isSi ? 'කරත්තය: $n | $total' : 'Cart: $n | $total';
  String get clearCart => isSi ? 'හිස් කරන්න' : 'Clear';
  String get pay => isSi ? 'මුදල් ගන්න' : 'Take cash';
  String get takeCash => isSi ? 'මුදල් ගන්න' : 'Take cash';
  String paymentTitle(String total) =>
      isSi ? 'මුදල් ගන්න — $total' : 'Take cash — $total';
  String get cash => isSi ? 'මුදල්' : 'Cash';
  /// Kept for older bills that were paid by QR before cash-only.
  String get qr => 'QR';
  String get tendered => isSi ? 'ලැබුණු මුදල් (Rs)' : 'Cash received (Rs)';
  String get exactAmount => isSi ? 'නිවැරදි මුදල' : 'Exact amount';
  String get cashOnlyHint =>
      isSi ? 'මෙම වෙළඳසැල මුදල් පමණි' : 'This shop takes cash only';
  String giveChange(String amount) =>
      isSi ? 'Rs $amount ඉතිරි දෙන්න' : 'Give Rs $amount change';
  String get noChangeDue =>
      isSi ? 'ඉතිරි මුදලක් නැත' : 'No change due';
  String get nextSale => isSi ? 'ඊළඟ විකුණුම' : 'Next sale';
  String get lastReceipt => isSi ? 'අවසන් රිසිට්' : 'Last receipt';
  String get reprintBill => isSi ? 'නැවත මුද්‍රණය' : 'Reprint bill';
  String get saleComplete => isSi ? 'විකුණුම් සාර්ථකයි' : 'Sale complete';
  String get saleSavedOffline =>
      isSi ? 'විකුණුම මෙම උපාංගයේ සුරැකිණි' : 'Sale saved on this device';
  String get noLastReceipt =>
      isSi ? 'අවසන් රිසිට් නැත' : 'No last receipt yet';
  String get cancel => isSi ? 'අවලංගු' : 'Cancel';
  String get addPhotoOptional =>
      isSi ? 'ඡායාරූපය එකතු කරන්න (විකල්ප)' : 'Add photo (optional)';
  String get takePhoto => isSi ? 'ඡායාරූපයක් ගන්න' : 'Take a photo';
  String get chooseFromGallery =>
      isSi ? 'ගැලරියෙන් තෝරන්න' : 'Choose from gallery';
  String get photoPreview => isSi ? 'ඡායාරූප පෙරදසුන' : 'Photo preview';
  String get keepingIcon => isSi ? 'අයිකනය තබා ඇත' : 'Keeping icon';
  String get chooseImage => isSi ? 'රූපය තෝරන්න' : 'Choose image';
  String get replacePhoto => isSi ? 'ඡායාරූපය වෙනස් කරන්න' : 'Replace photo';
  String get removePhoto => isSi ? 'ඡායාරූපය ඉවත් කරන්න' : 'Remove photo';
  String get confirm => isSi ? 'තහවුරු' : 'Confirm';
  String get continueLabel => isSi ? 'ඉදිරියට' : 'Continue';

  String get ownerOnlyReceive =>
      isSi ? 'හිමිකරුට පමණයි — බඩු ලැබුණා' : 'Owner only — receive stock';
  String get packQty => isSi ? 'පැකට් ගණන' : 'Pack quantity';
  String get typeCode => isSi ? 'කේතය ටයිප් කරන්න' : 'Type barcode / code';
  String get byName => isSi ? 'නමින්' : 'By name';
  String get scanPaused =>
      isSi ? 'ස්කෑන් නවතා ඇත — තහවුරු කරන්න' : 'Scan paused — confirm first';
  String get unknownCode => isSi ? 'නොදන්නා කේතය' : 'Unknown code';
  String linkProduct(String code) => isSi
      ? '$code\nනිෂ්පාදනයකට සම්බන්ධ කරන්නද?'
      : '$code\nLink to a product?';
  String get no => isSi ? 'නැත' : 'No';
  String get search => isSi ? 'සොයන්න' : 'Search';
  String get addToDraft => isSi ? 'කෙටුම්පතට' : 'Add to draft';
  String get draftAdded => isSi ? 'කෙටුම්පතට එකතු විය' : 'Added to draft';
  String get pickProduct => isSi ? 'නිෂ්පාදනය තෝරන්න' : 'Select product';
  String receivedOk(String id) =>
      isSi ? 'බඩු ලැබුණා — $id' : 'Stock received — $id';
  String get draftCancelled =>
      isSi ? 'කෙටුම්පත අවලංගුයි — තොගය නොවෙනස්' : 'Draft cancelled — stock unchanged';
  String get confirmReceive => isSi ? 'තහවුරු කරන්න' : 'Confirm receive';
  String get paymentOrUnknown =>
      isSi ? 'හඳුනා නොගත් කේතය' : 'Unrecognized code';
  String receivePreview({
    required int packs,
    required int unitsPerPack,
    required int oldBal,
    required int incoming,
    required int newBal,
    String unitWord = 'pieces',
  }) =>
      isSi
          ? '$packs පැකට් × $unitsPerPack $unitWord = $incoming $unitWord එකතු වේ\nපැරණි: $oldBal → අලුත්: $newBal'
          : '$packs packs × $unitsPerPack $unitWord = $incoming $unitWord added\nWas: $oldBal → New: $newBal';
  String receivePlainWords({
    required int packs,
    required int unitsPerPack,
    required int incoming,
    required String unitWord,
  }) =>
      isSi
          ? '$packs පැකට් × $unitsPerPack $unitWord = $incoming $unitWord එකතු වේ'
          : '$packs packs × $unitsPerPack $unitWord = $incoming $unitWord added';

  String countTitle(String name) =>
      isSi ? '$name ගණන් බලන්න' : 'Count $name';
  String measuredLabel(String unit) =>
      isSi ? 'මැනුම ($unit)' : 'Measured ($unit)';
  String get save => isSi ? 'සුරකින්න' : 'Save';
  String countResult(int expected, int measured, int variance, String unit) =>
      isSi
          ? 'අපේක්ෂිත $expected, මැනුම $measured, විමර්ශනයට $variance $unit'
          : 'Expected $expected, measured $measured, to investigate $variance $unit';
  String wasteTitle(String name) =>
      isSi ? '$name අපතේ' : 'Waste — $name';
  String qtyLabel(String unit) =>
      isSi ? 'ප්‍රමාණය ($unit)' : 'Quantity ($unit)';
  String get shiftRequired => isSi ? 'ශිෆ්ට් අවශ්‍යයි' : 'Shift required';
  String wasteOk(int qty, String unit) =>
      isSi ? 'අපතේ $qty $unit' : 'Waste recorded: $qty $unit';

  String get reportsTitle => isSi ? 'වාර්තා' : 'Reports';
  String get openingCash => isSi ? 'ආරම්භක මුදල්' : 'Opening cash';
  String get openingCashAsk => isSi
      ? 'ලාච්චුවේ කොපමණ මුදල් තිබේද?'
      : 'How much cash is in the drawer?';
  String get openingCashHint => isSi
      ? 'ඇත්තටම ගණන් කළ මුදල ඇතුල් කරන්න'
      : 'Enter the amount you actually counted';
  String get openShiftAction => isSi ? 'ශිෆ්ට් අරඹන්න' : 'Open shift';
  String get cashSales => isSi ? 'මුදල් විකුණුම්' : 'Cash sales';
  String get legacyQrSales =>
      isSi ? 'පැරණි QR විකුණුම් (ලාච්චුවට නැත)' : 'Older QR sales (not in drawer)';
  String get expectedDrawer =>
      isSi ? 'අපේක්ෂිත ලාච්චුව' : 'Expected drawer';
  String get salesCount => isSi ? 'විකුණුම් ගණන' : 'Sales count';
  String get pendingSync => isSi ? 'පොරොත්තු sync' : 'Pending sync';
  String get lastSync => isSi ? 'අවසන් sync' : 'Last sync';
  String get none => isSi ? 'නැත' : 'None';
  String get syncNow => isSi ? 'දැන් සමමුහුර්ත කරන්න' : 'Sync now';
  String get closeShift => isSi ? 'ශිෆ්ට් වසන්න' : 'Close shift';
  String get refresh => isSi ? 'නැවුම් කරන්න' : 'Refresh';
  String get countDrawerFirst => isSi
      ? 'පළමුව ලාච්චුවේ මුදල් ගණන් කරන්න'
      : 'First, count the cash in the drawer';
  String get countedCashLabel =>
      isSi ? 'ගණන් කළ මුදල් (Rs)' : 'Counted cash (Rs)';
  String get closeShiftReview => isSi
      ? 'අපේක්ෂිත මුදල සහ වෙනස පරීක්ෂා කරන්න'
      : 'Check expected amount and any difference';
  String differenceLabel(String amount) =>
      isSi ? 'වෙනස: $amount' : 'Difference: $amount';
  String get confirmCloseShift =>
      isSi ? 'ශිෆ්ට් වසන්න තහවුරුයි' : 'Confirm close shift';
  String get rs => 'Rs';
  String shiftClosed(String expected, String variance) => isSi
      ? 'වසන ලදී. අපේක්ෂිත $expected, වෙනස $variance'
      : 'Closed. Expected $expected, difference $variance';
  String get syncOk => isSi ? 'සමමුහුර්තය සාර්ථකයි' : 'Sync succeeded';
  String syncFail(String err) =>
      isSi ? 'සමමුහුර්තය අසාර්ථකයි: $err' : 'Sync failed: $err';
  String get practiceShop =>
      isSi ? 'පුහුණු දත්ත (ඩෙමෝ)' : 'Practice data (demo)';
  String get liveShop =>
      isSi ? 'සැබෑ වෙළඳසැල් දත්ත' : 'Live shop records';
  String get ownerSetup =>
      isSi ? 'හිමිකරු සැකසුම්' : 'Owner setup';

  String get saveUrl => isSi ? 'URL සුරකින්න' : 'Save URL';
  String get urlSaved => isSi ? 'API URL සුරකින ලදී' : 'API URL saved';
  String get reprintByBill =>
      isSi ? 'බිල් අංකයෙන් නැවත මුද්‍රණය' : 'Reprint by bill number';
  String get noBill => isSi ? 'බිල් නැත' : 'Bill not found';
  String get showPdfAgain =>
      isSi ? 'PDF නැවත පෙන්වන්න' : 'Show PDF again';
  String get printerAddress =>
      isSi ? 'Printer ලිපිනය (BT MAC / USB)' : 'Printer address (BT MAC / USB)';
  String get printerHelp => isSi
      ? 'උදා: XPrinter XP-P502A 58mm — භෞතික පරීක්ෂාව ඉතිරියි'
      : 'Candidate: XPrinter XP-P502A 58mm — physical verify pending';
  String get printerTest =>
      isSi ? 'Printer පරීක්ෂා මාර්ගය' : 'Printer test path';
  String get printerConfigured => isSi
      ? 'Printer සකසා ඇත (භෞතික මුද්‍රණයට උපකරණ පරීක්ෂාව අවශ්‍යයි)'
      : 'Printer adapter configured (physical device check still needed)';
  String get printerEmpty => isSi
      ? 'Printer ලිපිනය හිස්ය — null adapter'
      : 'Printer address empty — using null adapter';
  String get apiHelper => isSi
      ? 'එකම Wi-Fi tablet: http://<PC-LAN-IP>:5000'
      : 'Tablet on same Wi-Fi: http://<PC-LAN-IP>:5000';

  String productName(String nameSi, String nameEn) => isSi ? nameSi : nameEn;

  // Owner admin hub
  String get ownerHome => isSi ? 'හිමිකරු' : 'Owner home';
  String get todaySummary => isSi ? 'අද සාරාංශය' : "Today's summary";
  String get quickActions => isSi ? 'ඉක්මන් ක්‍රියා' : 'Quick actions';
  String get prices => isSi ? 'මිල ගණන්' : 'Prices';
  String get soldOut => isSi ? 'අවසන් විය' : 'Sold out';
  String get needsRestock => isSi ? 'නැවත තොගය අවශ්‍යයි' : 'Needs restock';
  String get tapToReceive =>
      isSi ? 'තට්ටු කර බඩු ලබා ගන්න' : 'Tap to receive a delivery';
  String get variances => isSi ? 'විමර්ශනයට' : 'To investigate';
  String get recentSales => isSi ? 'මෑත විකුණුම්' : 'Recent sales';
  String get cashInOut => isSi ? 'මුදල් ඇතුල්/පිට' : 'Cash in / out';
  String get cashIn => isSi ? 'මුදල් ඇතුල්' : 'Cash in';
  String get cashOut => isSi ? 'මුදල් පිට' : 'Cash out';
  String get reason => isSi ? 'හේතුව' : 'Reason';
  String get amountRs => isSi ? 'මුදල (Rs)' : 'Amount (Rs)';
  String get editPrice => isSi ? 'මිල වෙනස් කරන්න' : 'Change price';
  String get sellingPrice => isSi ? 'විකුණුම් මිල (Rs)' : 'Selling price (Rs)';
  String get priceUpdated => isSi ? 'මිල යාවත්කාලීනයි' : 'Price updated';
  String get shiftOpen => isSi ? 'ශිෆ්ට් විවෘතයි' : 'Shift open';
  String get shiftClosedLabel => isSi ? 'ශිෆ්ට් වසා ඇත' : 'Shift closed';
  String get investigateHint => isSi
      ? 'වෙනස්කම් = විමර්ශනයට. සේවක සොරකම් නිගමනය නොකරන්න.'
      : 'Differences are for investigation. Do not infer theft.';
  String get totalToday => isSi ? 'අද එකතුව' : 'Today total';
  String get billsToday => isSi ? 'අද බිල්' : 'Bills today';
  String get openReceive => receive;
  String get openStock => stock;
  String get openCount => countStock;
  String get openReports => reports;
  String get openPrices => prices;
  String get refunds => isSi ? 'ආපසු ගෙවීම්' : 'Refunds';
  String get noLowStock =>
      isSi ? 'අඩු හෝ අවසන් තොග අයිතම නැත' : 'No sold-out or low-stock items';
  String get noVariances => isSi ? 'විමර්ශන වාර්තා නැත' : 'No variance records';
  String get adminPanel => isSi ? 'පරිපාලන පැනලය' : 'Admin panel';
  String unitWord(String stockUnit) {
    if (isSi) {
      switch (stockUnit) {
        case 'g':
          return 'ග්‍රෑම්';
        case 'ml':
          return 'මිලිලීටර්';
        default:
          return 'කැබලි';
      }
    }
    switch (stockUnit) {
      case 'g':
        return 'grams';
      case 'ml':
        return 'ml';
      default:
        return 'pieces';
    }
  }

  // Catalogue management
  String get manageItems => isSi ? 'භාණ්ඩ කළමනාකරණය' : 'Manage items';
  String get addItem => isSi ? 'නව භාණ්ඩය' : 'Add item';
  String get addFlavour => isSi ? 'නව රසය' : 'Add flavour';
  String get editItem => isSi ? 'සංස්කරණය' : 'Edit item';
  String get sellableItems => isSi ? 'විකුණුම් භාණ්ඩ' : 'Sellable items';
  String get flavoursTab => isSi ? 'අයිස් රස' : 'Ice flavours';
  String get addStock => isSi ? 'තොගය එකතු කරන්න' : 'Add stock';
  String get setStock => isSi ? 'තොගය සකසන්න' : 'Set stock';
  String get nameEn => isSi ? 'නම (English)' : 'Name (English)';
  String get nameSi => isSi ? 'නම (සිංහල)' : 'Name (Sinhala)';
  String get category => isSi ? 'වර්ගය' : 'Category';
  String get stockUnit => isSi ? 'තොග ඒකකය' : 'Stock unit';
  String get openingQty => isSi ? 'ආරම්භක තොගය' : 'Opening quantity';
  String get openingGrams => isSi ? 'ආරම්භක ග්‍රෑම්' : 'Opening grams';
  String get scoopGrams => isSi ? 'ස්කූප් එකක ග්‍රෑම්' : 'Grams per scoop';
  String get barcodeOptional => isSi ? 'බාර්කෝඩ් (විකල්ප)' : 'Barcode (optional)';
  String get scanWithWebcam =>
      isSi ? 'Webcam එකෙන් ස්කෑන් කරන්න' : 'Scan with webcam';
  String get scanToSell =>
      isSi ? 'කේතය ස්කෑන් කර විකුණන්න' : 'Scan code to sell';
  String get scanHintWebcam => isSi
      ? 'භාණ්ඩ බාර්කෝඩ් webcam ඉදිරියේ තබන්න'
      : 'Hold the product barcode in front of the webcam';
  String get scannedUnknown =>
      isSi ? 'මෙම කේතය භාණ්ඩයකට සම්බන්ධ නැත' : 'This code is not linked to a product';
  String scannedAdded(String name) =>
      isSi ? 'කරත්තයට එකතු විය: $name' : 'Added to cart: $name';
  String get tubCostOptional =>
      isSi ? 'ටබ් පිරිවැය Rs (විකල්ප)' : 'Tub cost Rs (optional)';
  String get pickIcon => isSi ? 'අයිකනය තෝරන්න' : 'Choose an icon';
  String get itemActive => isSi ? 'සක්‍රීයයි' : 'Active';
  String get itemAdded => isSi ? 'භාණ්ඩය එකතු විය' : 'Item added';
  String get flavourAdded => isSi ? 'රසය එකතු විය' : 'Flavour added';
  String get itemUpdated => isSi ? 'යාවත්කාලීනයි' : 'Item updated';
  String get noItemsYet => isSi ? 'භාණ්ඩ නැත — එකතු කරන්න' : 'No items yet — add one';
  String get noFlavoursYet =>
      isSi ? 'රස නැත — නව රසයක් එකතු කරන්න' : 'No flavours yet — add one';
  String stockAdded(int qty, String unit) =>
      isSi ? 'තොගය +$qty $unit' : 'Stock +$qty $unit';
  String get openManageItems => manageItems;

  String get demandForecast => isSi ? 'ඉල්ලුම් අනාවැකිය' : 'Demand forecast';
  String get fishBuns => isSi ? 'මාළු බනිස්' : 'Fish buns';
  String get leftoverBuns =>
      isSi ? 'හෙටට ඉතිරි හොඳ බනිස්' : 'Buns still good for tomorrow';
  String get suggestedOrder => isSi ? 'යෝජිත ඇණවුම' : 'Suggested order';
  String get youChooseOrder =>
      isSi ? 'අවසන් ඇණවුම ඔබ තෝරන්න' : 'You choose the final order quantity';
  String get shopCalendar => isSi ? 'වෙළඳසැල් දින දර්ශනය' : 'Shop Calendar';
  String get today => isSi ? 'අද' : 'Today';
  String get openDay => isSi ? 'විවෘතයි' : 'Open';
  String get closedDay => isSi ? 'වසා ඇත' : 'Closed';
  String get reminder => isSi ? 'මතක් කිරීම' : 'Reminder';
  String get note => isSi ? 'සටහන' : 'Note';
  String get upcoming => isSi ? 'ඉදිරියට' : 'Upcoming';
  String get markDone => isSi ? 'අවසන් කළා' : 'Done';
  String get ownerOnly => isSi ? 'හිමිකරුට පමණයි' : 'Owner only';
  String get showToStaff => isSi ? 'කාර්ය මණ්ඩලයට පෙන්වන්න' : 'Show to staff';
  String get shopClosedTomorrow =>
      isSi ? 'හෙට වෙළඳසැල වසා ඇත' : 'Shop closed tomorrow';
}
