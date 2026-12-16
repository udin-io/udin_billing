# Changelog

## 0.3.0

- A spend now splits across a user's lots through
  `UdinBilling.Allocation.split/2`, a pure function on the lots' remaining
  units. Behaviour is unchanged. Apps can now prove the rule that keeps a user
  within what their plans grant, as ReelsChef does with Lynx.
- Breaking: `UdinBilling.Grant.unlimited?/1` is gone; nothing called it
  after the move.
