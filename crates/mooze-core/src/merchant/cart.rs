//! Cart, keypad entry and sale validation.
//!
//! Prices and totals are integer cents: a sale is charged in cents, and a
//! sum of `f64` reais can land a hair off a whole cent.

use serde::{Deserialize, Serialize};

use crate::pix::rules::amount_in_cents;

/// Validation code: empty item name.
pub const CART_ITEM_NAME_EMPTY: &str = "cart_item.name_empty";
/// Validation code: price not above zero.
pub const CART_ITEM_PRICE_INVALID: &str = "cart_item.price_invalid";
/// Validation code: quantity not above zero.
pub const CART_ITEM_QUANTITY_INVALID: &str = "cart_item.quantity_invalid";

/// Smallest sale the finish button accepts, in cents (R$ 20,00).
pub const MIN_SALE_CENTS: u64 = 2000;
/// Largest keypad value in cents (R$ 9.999,99).
pub const MAX_KEYPAD_CENTS: u64 = 999_999;

/// One cart line.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CartItem {
    pub product_id: i64,
    pub name: String,
    /// Unit price in cents.
    pub price_cents: u64,
    pub quantity: u32,
}

impl CartItem {
    /// `price_cents * quantity`, saturating.
    pub fn total_cents(&self) -> u64 {
        self.price_cents.saturating_mul(u64::from(self.quantity))
    }

    /// True when the item passes [`Self::validate`].
    pub fn is_valid(&self) -> bool {
        self.validate().is_none()
    }

    /// Stable error code, or `None` when valid.
    pub fn validate(&self) -> Option<&'static str> {
        if self.name.is_empty() {
            return Some(CART_ITEM_NAME_EMPTY);
        }
        if self.price_cents == 0 {
            return Some(CART_ITEM_PRICE_INVALID);
        }
        if self.quantity == 0 {
            return Some(CART_ITEM_QUANTITY_INVALID);
        }
        None
    }
}

/// Cart keyed by product id. Keeps insertion order.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct Cart {
    items: Vec<CartItem>,
}

impl Cart {
    /// Empty cart.
    pub fn new() -> Self {
        Self::default()
    }

    /// Adds one unit. A new product enters with quantity 1.
    pub fn add_item(&mut self, product_id: i64, name: &str, price_cents: u64) {
        match self.items.iter_mut().find(|i| i.product_id == product_id) {
            Some(i) => i.quantity += 1,
            None => self.items.push(CartItem { product_id, name: name.to_owned(), price_cents, quantity: 1 }),
        }
    }

    /// Adds one unit of a product whose price is stored in reais
    /// ([`crate::merchant::Product::price`]), at its nearest cent.
    pub fn add_product(&mut self, product_id: i64, name: &str, price_brl: f64) {
        self.add_item(product_id, name, amount_in_cents(price_brl));
    }

    /// Removes one unit. A line at quantity 1 leaves the cart.
    pub fn remove_item(&mut self, product_id: i64) {
        if let Some(pos) = self.items.iter().position(|i| i.product_id == product_id) {
            if self.items[pos].quantity > 1 {
                self.items[pos].quantity -= 1;
            } else {
                self.items.remove(pos);
            }
        }
    }

    /// Adds when `increment`, else removes.
    pub fn update_quantity(&mut self, product_id: i64, name: &str, price_cents: u64, increment: bool) {
        if increment {
            self.add_item(product_id, name, price_cents);
        } else {
            self.remove_item(product_id);
        }
    }

    /// Adds a loose keypad value as its own line. `now_ms` is the product id.
    /// A zero value is ignored.
    pub fn add_loose_value(&mut self, now_ms: u64, label: &str, value_cents: u64) {
        if value_cents > 0 {
            self.add_item(now_ms as i64, label, value_cents);
        }
    }

    /// Sum of line totals in cents, saturating.
    pub fn total_cents(&self) -> u64 {
        self.items.iter().fold(0, |s, i| s.saturating_add(i.total_cents()))
    }

    /// Empties the cart.
    pub fn clear(&mut self) {
        self.items.clear();
    }

    /// Quantity of one product, 0 if absent.
    pub fn quantity_for(&self, product_id: i64) -> u32 {
        self.items.iter().find(|i| i.product_id == product_id).map_or(0, |i| i.quantity)
    }

    /// Lines in insertion order.
    pub fn items(&self) -> &[CartItem] {
        &self.items
    }

    /// True if empty.
    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }
}

/// Keypad value typed digit by digit, in cents. Display starts at "0.00".
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct KeypadValue {
    cents: u64,
}

impl KeypadValue {
    /// Zero.
    pub fn new() -> Self {
        Self::default()
    }

    /// Appends a digit (0-9). Values above [`MAX_KEYPAD_CENTS`] are rejected.
    pub fn add_digit(&mut self, digit: u8) {
        if digit > 9 {
            return;
        }
        let next = self.cents.saturating_mul(10).saturating_add(u64::from(digit));
        if next > MAX_KEYPAD_CENTS {
            return;
        }
        self.cents = next;
    }

    /// Drops the last digit.
    pub fn delete_digit(&mut self) {
        self.cents /= 10;
    }

    /// Resets to zero.
    pub fn clear(&mut self) {
        self.cents = 0;
    }

    /// Value in cents.
    pub fn cents(&self) -> u64 {
        self.cents
    }

    /// Display text with two decimals, as `toStringAsFixed(2)`.
    pub fn display(&self) -> String {
        format!("{}.{:02}", self.cents / 100, self.cents % 100)
    }

    /// Moves the typed value into `cart` as a loose line and resets.
    pub fn add_to_cart(&mut self, cart: &mut Cart, now_ms: u64, label: &str) {
        cart.add_loose_value(now_ms, label, self.cents);
        self.clear();
    }
}

/// Sale validation error.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum MerchantValidationError {
    None,
    BelowMinimum,
    AboveTransaction,
    AboveRemaining,
    InvalidAmount,
}

/// Sale validation result. `amount` is the limit that was hit.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct MerchantValidation {
    pub error: MerchantValidationError,
    pub amount: Option<f64>,
    pub is_valid: bool,
}

impl MerchantValidation {
    /// Valid result.
    pub fn valid() -> Self {
        Self { error: MerchantValidationError::None, amount: None, is_valid: true }
    }

    fn failure(error: MerchantValidationError, amount: f64) -> Self {
        Self { error, amount: Some(amount), is_valid: false }
    }
}

/// User limits the validation needs (from the user levels API).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SaleLimits {
    pub absolute_min_limit: f64,
    pub allowed_spending: f64,
}

/// Validates a sale total in cents against the user limits, compared in
/// whole cents.
///
/// Missing limits (still loading or failed) and a zero total are valid.
pub fn validate_sale(total_cents: u64, limits: Option<SaleLimits>) -> MerchantValidation {
    let Some(l) = limits else {
        return MerchantValidation::valid();
    };
    if total_cents == 0 {
        return MerchantValidation::valid();
    }
    if total_cents < amount_in_cents(l.absolute_min_limit) {
        return MerchantValidation::failure(MerchantValidationError::BelowMinimum, l.absolute_min_limit);
    }
    if total_cents > amount_in_cents(l.allowed_spending) {
        return MerchantValidation::failure(MerchantValidationError::AboveTransaction, l.allowed_spending);
    }
    MerchantValidation::valid()
}

/// True if the finish-sale button is enabled. `None` total means no validation.
pub fn can_finish_sale(total_cents: Option<u64>) -> bool {
    total_cents.is_none_or(|t| t >= MIN_SALE_CENTS)
}

/// True if the "minimum sale" hint shows (total above zero but under the minimum).
pub fn shows_min_sale_hint(total_cents: Option<u64>) -> bool {
    total_cents.is_some_and(|t| t > 0 && t < MIN_SALE_CENTS)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cart_add_remove_total_order() {
        let mut c = Cart::new();
        c.add_item(2, "Pão", 150);
        c.add_item(1, "Café", 400);
        c.add_item(2, "Pão", 150);
        assert_eq!(c.quantity_for(2), 2);
        assert_eq!(c.total_cents(), 700);
        assert_eq!(c.items().iter().map(|i| i.product_id).collect::<Vec<_>>(), [2, 1]);
        c.update_quantity(2, "Pão", 150, false);
        c.remove_item(1);
        c.remove_item(42);
        assert_eq!(c.items().len(), 1);
        assert_eq!(c.quantity_for(1), 0);
        c.clear();
        assert!(c.is_empty());
    }

    /// Prices stored in reais enter at their exact cents, so the total is
    /// the sum of the typed prices. In `f64`, 0.08 + 16.13 + 3.79 is
    /// 19.999…, under the minimum sale, and 0.29 * 100 truncates to 28.
    #[test]
    fn product_prices_in_reais_sum_to_exact_cents() {
        let mut c = Cart::new();
        c.add_product(1, "a", 0.08);
        c.add_product(2, "b", 16.13);
        c.add_product(3, "c", 3.79);
        assert_eq!(c.total_cents(), MIN_SALE_CENTS);
        assert!(can_finish_sale(Some(c.total_cents())));
        assert!(!shows_min_sale_hint(Some(c.total_cents())));
        c.clear();
        c.add_product(4, "d", 0.29);
        c.add_product(4, "d", 0.29);
        c.add_product(5, "e", 20.06);
        assert_eq!(c.total_cents(), 2064);
    }

    #[test]
    fn cart_item_validation() {
        let i = CartItem { product_id: 1, name: "x".into(), price_cents: 200, quantity: 3 };
        assert_eq!(i.total_cents(), 600);
        assert!(i.is_valid());
        assert_eq!(CartItem { quantity: 0, ..i.clone() }.validate(), Some(CART_ITEM_QUANTITY_INVALID));
        assert_eq!(CartItem { price_cents: 0, ..i.clone() }.validate(), Some(CART_ITEM_PRICE_INVALID));
        assert_eq!(CartItem { name: String::new(), ..i }.validate(), Some(CART_ITEM_NAME_EMPTY));
    }

    #[test]
    fn keypad_handlers() {
        let mut k = KeypadValue::new();
        assert_eq!(k.display(), "0.00");
        for d in [1, 2, 3, 4] {
            k.add_digit(d);
        }
        assert_eq!(k.display(), "12.34");
        k.delete_digit();
        assert_eq!(k.display(), "1.23");
        for d in [9, 9, 9, 9] {
            k.add_digit(d);
        }
        assert_eq!(k.display(), "1239.99", "the digit that would pass 9999.99 is rejected");
        k.add_digit(9);
        assert_eq!(k.cents(), 123_999);
        let mut cart = Cart::new();
        k.add_to_cart(&mut cart, 1_700_000_000_000, "Valor avulso");
        assert_eq!(cart.items()[0].product_id, 1_700_000_000_000);
        assert_eq!(cart.total_cents(), 123_999);
        assert_eq!(k.display(), "0.00");
        k.add_to_cart(&mut cart, 1, "x");
        assert_eq!(cart.items().len(), 1);
    }

    #[test]
    fn sale_rules() {
        let l = Some(SaleLimits { absolute_min_limit: 20.0, allowed_spending: 500.0 });
        assert!(validate_sale(0, l).is_valid);
        assert!(validate_sale(1000, None).is_valid);
        let v = validate_sale(1000, l);
        assert_eq!((v.error, v.amount), (MerchantValidationError::BelowMinimum, Some(20.0)));
        assert_eq!(validate_sale(1999, l).error, MerchantValidationError::BelowMinimum);
        assert!(validate_sale(2000, l).is_valid);
        assert!(validate_sale(50_000, l).is_valid);
        let v = validate_sale(50_001, l);
        assert_eq!((v.error, v.amount), (MerchantValidationError::AboveTransaction, Some(500.0)));
        assert!(can_finish_sale(None));
        assert!(!can_finish_sale(Some(1999)));
        assert!(can_finish_sale(Some(2000)));
        assert!(shows_min_sale_hint(Some(500)));
        assert!(shows_min_sale_hint(Some(1999)));
        assert!(!shows_min_sale_hint(Some(2000)));
        assert!(!shows_min_sale_hint(Some(0)));
    }

    /// Limits whose reais are not exact in `f64` hold at their exact cents.
    #[test]
    fn sale_limits_at_exact_cents() {
        let l = Some(SaleLimits { absolute_min_limit: 0.29, allowed_spending: 20.06 });
        assert_eq!(validate_sale(28, l).error, MerchantValidationError::BelowMinimum);
        assert!(validate_sale(29, l).is_valid);
        assert!(validate_sale(2006, l).is_valid);
        assert_eq!(validate_sale(2007, l).error, MerchantValidationError::AboveTransaction);
    }
}
