// Keep the predicates independent of lsblk and the UI for differential tests.
pub fn eligible(size: u64, whole: bool, writable: bool, protected: bool, device: bool) -> bool {
    whole && writable && !protected && device && size >= 2 * (1 << 30)
}

pub fn valid_layout(
    erase: bool,
    efi: bool,
    encrypt: bool,
    eligible: bool,
    root: bool,
    esp: bool,
) -> bool {
    if erase {
        eligible && (!encrypt || efi)
    } else {
        !encrypt && root && if efi { esp } else { eligible }
    }
}
