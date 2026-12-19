pub fn confirm(dialog: bool, yes: bool, press: bool, plain: bool) -> bool {
    dialog && yes && press && plain
}

pub fn next_page(index: usize, count: usize, forward: bool) -> usize {
    assert!(index < count);
    if forward {
        (index + 1) % count
    } else if index == 0 {
        count - 1
    } else {
        index - 1
    }
}
