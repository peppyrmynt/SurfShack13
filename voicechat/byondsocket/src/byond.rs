//! Exports functions the way BYOND calls them, a smaller version of what rust-g does.
//! See <https://github.com/tgstation/rust-g/blob/master/src/byond.rs>
//!
//! Exported functions must not panic, that would take DreamDaemon down with them.

use std::{
    cell::RefCell,
    ffi::{c_char, c_int, CStr, CString},
};

thread_local! {
    /// BYOND copies the returned string after the call, so it has to outlive it.
    static RETURN_STRING: RefCell<CString> = RefCell::new(CString::default());
}

/// The argument at `index`, or an empty string if there are fewer.
///
/// # Safety
/// `argv` must point to `argc` valid C strings.
pub unsafe fn arg(argc: c_int, argv: *const *const c_char, index: usize) -> String {
    if index >= usize::try_from(argc).unwrap_or(0) {
        return String::new();
    }
    unsafe { CStr::from_ptr(*argv.add(index)) }
        .to_string_lossy()
        .into_owned()
}

/// Keeps `value` alive until the next call, and returns a pointer to it.
pub fn byond_return(value: String) -> *const c_char {
    // Only fails if there is a null byte in it, which can't be part of a C string
    let value = CString::new(value).unwrap_or_default();
    RETURN_STRING.with(|cell| {
        cell.replace(value);
        cell.borrow().as_ptr()
    })
}

/// Exports a function that takes strings and returns one.
/// From DM: `call_ext("path/to/library", "name")(first, second)`
macro_rules! byond_fn {
    (fn $name:ident($($arg:ident),+) $body:block) => {
        /// # Safety
        /// Only for BYOND to call.
        #[no_mangle]
        pub unsafe extern "C" fn $name(
            argc: ::std::ffi::c_int,
            argv: *const *const ::std::ffi::c_char,
        ) -> *const ::std::ffi::c_char {
            let mut args = (0..).map(|index| unsafe { $crate::byond::arg(argc, argv, index) });
            $(let $arg = args.next().unwrap_or_default();)+
            $crate::byond::byond_return($body)
        }
    };
}
