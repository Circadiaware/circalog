//! Native Windows boundary for Circalog direct pairing.
//!
//! Snow owns all Noise key generation, handshake and transport state. This
//! module only supplies allocator helpers, a C ABI, and current-user DPAPI
//! protection for the device identity file. Keys never cross into Dart as
//! plaintext: only opaque handles, completed bindings and learned public keys do.

use std::ffi::c_void;
use std::fs;
use std::path::{Path, PathBuf};
use std::ptr;
use std::slice;
use std::sync::{Mutex, OnceLock};

use snow::{Builder, HandshakeState, TransportState};

const PARAMS: &str = "Noise_XX_25519_ChaChaPoly_BLAKE2s";
const ERR_ARG: i32 = -1;
const ERR_STORE: i32 = -2;
const ERR_SNOW: i32 = -3;
const ERR_MISSING: i32 = -4;
const ERR_PIN: i32 = -5;
const ERR_STATE: i32 = -8;

#[cfg(target_os = "windows")]
#[repr(C)]
struct DataBlob {
    cb_data: u32,
    pb_data: *mut u8,
}

#[cfg(target_os = "windows")]
#[link(name = "crypt32")]
unsafe extern "system" {
    fn CryptProtectData(
        data_in: *const DataBlob,
        description: *const u16,
        entropy: *const DataBlob,
        reserved: *mut c_void,
        prompt: *mut c_void,
        flags: u32,
        data_out: *mut DataBlob,
    ) -> i32;
    fn CryptUnprotectData(
        data_in: *const DataBlob,
        description: *mut *mut u16,
        entropy: *const DataBlob,
        reserved: *mut c_void,
        prompt: *mut c_void,
        flags: u32,
        data_out: *mut DataBlob,
    ) -> i32;
}

#[cfg(target_os = "windows")]
#[link(name = "kernel32")]
unsafe extern "system" {
    fn LocalFree(memory: *mut c_void) -> *mut c_void;
}

#[cfg(target_os = "windows")]
// Current-user protection only; never show a prompt from a background FFI call.
const DPAPI_FLAGS: u32 = 0x1;

#[cfg(target_os = "windows")]
fn dpapi(data: &[u8], protect: bool) -> Result<Vec<u8>, i32> {
    if data.len() > u32::MAX as usize {
        return Err(ERR_ARG);
    }
    let input = DataBlob {
        cb_data: data.len() as u32,
        pb_data: data.as_ptr() as *mut u8,
    };
    let mut output = DataBlob {
        cb_data: 0,
        pb_data: ptr::null_mut(),
    };
    let ok = unsafe {
        if protect {
            CryptProtectData(
                &input,
                ptr::null(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null_mut(),
                DPAPI_FLAGS,
                &mut output,
            )
        } else {
            CryptUnprotectData(
                &input,
                ptr::null_mut(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null_mut(),
                DPAPI_FLAGS,
                &mut output,
            )
        }
    };
    if ok == 0 || output.pb_data.is_null() {
        return Err(ERR_STORE);
    }
    Ok(unsafe {
        let bytes = slice::from_raw_parts(output.pb_data, output.cb_data as usize).to_vec();
        LocalFree(output.pb_data as *mut c_void);
        bytes
    })
}

fn scrub(bytes: &mut [u8]) {
    for byte in bytes {
        unsafe { ptr::write_volatile(byte, 0) };
    }
}

#[cfg(target_os = "windows")]
fn identity_path(dir: &Path) -> PathBuf {
    dir.join("identity.bin")
}

#[cfg(target_os = "windows")]
fn handle_for(public: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::from("key-");
    for byte in public {
        out.push(HEX[(*byte >> 4) as usize] as char);
        out.push(HEX[(*byte & 15) as usize] as char);
    }
    out
}

#[cfg(target_os = "windows")]
fn load_identity(dir: &Path) -> Result<([u8; 32], [u8; 32]), i32> {
    let encrypted = fs::read(identity_path(dir)).map_err(|_| ERR_STORE)?;
    let mut clear = dpapi(&encrypted, false)?;
    if clear.len() != 64 {
        scrub(&mut clear);
        return Err(ERR_STORE);
    }
    let mut private = [0u8; 32];
    let mut public = [0u8; 32];
    private.copy_from_slice(&clear[..32]);
    public.copy_from_slice(&clear[32..]);
    scrub(&mut clear);
    Ok((private, public))
}

#[cfg(target_os = "windows")]
fn write_identity(dir: &Path, private: &[u8], public: &[u8]) -> Result<(), i32> {
    let mut clear = [0u8; 64];
    clear[..32].copy_from_slice(private);
    clear[32..].copy_from_slice(public);
    let encrypted = dpapi(&clear, true);
    scrub(&mut clear);
    let encrypted = encrypted?;
    fs::create_dir_all(dir).map_err(|_| ERR_STORE)?;
    let destination = identity_path(dir);
    let temporary = dir.join("identity.new");
    fs::write(&temporary, &encrypted).map_err(|_| ERR_STORE)?;
    if destination.exists() {
        let _ = fs::remove_file(&temporary);
        return Err(ERR_STORE);
    }
    fs::rename(&temporary, &destination).map_err(|_| ERR_STORE)
}

fn params() -> Result<snow::params::NoiseParams, i32> {
    PARAMS.parse().map_err(|_| ERR_SNOW)
}

#[unsafe(no_mangle)]
pub extern "C" fn circalog_pairing_alloc(len: usize) -> *mut u8 {
    let mut bytes = vec![0u8; len.max(1)].into_boxed_slice();
    let pointer = bytes.as_mut_ptr();
    std::mem::forget(bytes);
    pointer
}

/// Safety: `pointer` and `len` must be the exact pair returned by the allocator.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn circalog_pairing_free(pointer: *mut u8, len: usize) {
    if pointer.is_null() {
        return;
    }
    unsafe {
        drop(Vec::from_raw_parts(pointer, 0, len.max(1)));
    }
}

fn input<'a>(pointer: *const u8, len: usize) -> Result<&'a [u8], i32> {
    if len == 0 {
        return Ok(&[]);
    }
    if pointer.is_null() || len > 32 * 1024 * 1024 + 64 {
        return Err(ERR_ARG);
    }
    Ok(unsafe { slice::from_raw_parts(pointer, len) })
}

fn output<'a>(pointer: *mut u8, cap: usize) -> Result<&'a mut [u8], i32> {
    if pointer.is_null() || cap == 0 || cap > 32 * 1024 * 1024 + 64 {
        return Err(ERR_ARG);
    }
    Ok(unsafe { slice::from_raw_parts_mut(pointer, cap) })
}

#[cfg(target_os = "windows")]
fn path_from(pointer: *const u8, len: usize) -> Result<PathBuf, i32> {
    let text = std::str::from_utf8(input(pointer, len)?).map_err(|_| ERR_ARG)?;
    if text.is_empty() {
        return Err(ERR_ARG);
    }
    Ok(PathBuf::from(text))
}

#[cfg(target_os = "windows")]
/// Create or load the one device identity for this vault directory. The file
/// contains only a current-user DPAPI blob. The returned handle names the
/// native identity; it is not a private key.
#[unsafe(no_mangle)]
pub extern "C" fn circalog_vault_identity(
    dir_ptr: *const u8,
    dir_len: usize,
    handle_ptr: *mut u8,
    handle_cap: usize,
    handle_len: *mut usize,
    public_ptr: *mut u8,
) -> i32 {
    let work = || -> Result<(), i32> {
        let dir = path_from(dir_ptr, dir_len)?;
        let (mut private, public) = match load_identity(&dir) {
            Ok(pair) => pair,
            Err(_) if !identity_path(&dir).exists() => {
                let builder = Builder::new(params()?);
                let mut keypair = builder.generate_keypair().map_err(|_| ERR_SNOW)?;
                let mut private: [u8; 32] = match keypair.private.as_slice().try_into() {
                    Ok(value) => value,
                    Err(_) => {
                        scrub(&mut keypair.private);
                        return Err(ERR_SNOW);
                    }
                };
                let public: [u8; 32] = match keypair.public.as_slice().try_into() {
                    Ok(value) => value,
                    Err(_) => {
                        scrub(&mut keypair.private);
                        scrub(&mut private);
                        return Err(ERR_SNOW);
                    }
                };
                scrub(&mut keypair.private);
                if let Err(code) = write_identity(&dir, &private, &public) {
                    scrub(&mut private);
                    return Err(code);
                }
                (private, public)
            }
            Err(code) => return Err(code),
        };
        let handle = handle_for(&public);
        let bytes = handle.as_bytes();
        if bytes.len() > handle_cap || handle_len.is_null() || public_ptr.is_null() {
            scrub(&mut private);
            return Err(ERR_ARG);
        }
        let out = match output(handle_ptr, handle_cap) {
            Ok(value) => value,
            Err(code) => {
                scrub(&mut private);
                return Err(code);
            }
        };
        out[..bytes.len()].copy_from_slice(bytes);
        unsafe {
            *handle_len = bytes.len();
            ptr::copy_nonoverlapping(public.as_ptr(), public_ptr, 32);
        }
        scrub(&mut private);
        Ok(())
    };
    work().err().unwrap_or(0)
}

#[cfg(target_os = "windows")]
/// Remove the local device identity. Existing approvals and sessions cannot
/// continue with it; this is intentionally separate from SQLite trust cleanup.
#[unsafe(no_mangle)]
pub extern "C" fn circalog_vault_clear(dir_ptr: *const u8, dir_len: usize) -> i32 {
    let work = || -> Result<(), i32> {
        let dir = path_from(dir_ptr, dir_len)?;
        match fs::remove_file(identity_path(&dir)) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(_) => Err(ERR_STORE),
        }
    };
    work().err().unwrap_or(0)
}

#[cfg(not(target_os = "windows"))]
#[unsafe(no_mangle)]
pub extern "C" fn circalog_vault_identity(
    _dir_ptr: *const u8,
    _dir_len: usize,
    _handle_ptr: *mut u8,
    _handle_cap: usize,
    _handle_len: *mut usize,
    _public_ptr: *mut u8,
) -> i32 {
    ERR_STORE
}

#[cfg(not(target_os = "windows"))]
#[unsafe(no_mangle)]
pub extern "C" fn circalog_vault_clear(_dir_ptr: *const u8, _dir_len: usize) -> i32 {
    ERR_STORE
}

/// Generate a fresh static keypair through Snow for the platform vault to wrap.
/// The caller must zero its private copy after the platform adapter stores it.
#[unsafe(no_mangle)]
pub extern "C" fn circalog_pairing_keypair(
    private_out: *mut u8,
    public_out: *mut u8,
) -> i32 {
    if private_out.is_null() || public_out.is_null() {
        return ERR_ARG;
    }
    let builder = match params() {
        Ok(value) => Builder::new(value),
        Err(code) => return code,
    };
    let mut keypair = match builder.generate_keypair() {
        Ok(value) => value,
        Err(_) => return ERR_SNOW,
    };
    if keypair.private.len() != 32 || keypair.public.len() != 32 {
        scrub(&mut keypair.private);
        return ERR_SNOW;
    }
    let mut private = [0u8; 32];
    private.copy_from_slice(&keypair.private);
    scrub(&mut keypair.private);
    unsafe {
        ptr::copy_nonoverlapping(private.as_ptr(), private_out, 32);
        ptr::copy_nonoverlapping(keypair.public.as_ptr(), public_out, 32);
    }
    scrub(&mut private);
    0
}

/// Start a fresh session from a platform-unwrapped Snow keypair. Windows uses
/// `circalog_session_new` with in-native DPAPI instead; Android calls this only
/// while the private bytes are live in memory after Keystore unwrapping.
#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_new_from_key(
    private_ptr: *const u8,
    public_ptr: *const u8,
    initiator: i32,
    expected_ptr: *const u8,
    session_out: *mut usize,
) -> i32 {
    let work = || -> Result<(), i32> {
        if session_out.is_null() || (initiator != 0 && initiator != 1) {
            return Err(ERR_ARG);
        }
        let provided_private = input(private_ptr, 32)?;
        let provided_public = input(public_ptr, 32)?;
        if provided_private.len() != 32 || provided_public.len() != 32 {
            return Err(ERR_ARG);
        }
        let mut private = [0u8; 32];
        let mut public = [0u8; 32];
        private.copy_from_slice(provided_private);
        public.copy_from_slice(provided_public);
        let expected = if expected_ptr.is_null() {
            None
        } else {
            let bytes = unsafe { slice::from_raw_parts(expected_ptr, 32) };
            match bytes.try_into() {
                Ok(value) => Some(value),
                Err(_) => {
                    scrub(&mut private);
                    return Err(ERR_ARG);
                }
            }
        };
        let params = match params() {
            Ok(value) => value,
            Err(code) => {
                scrub(&mut private);
                return Err(code);
            }
        };
        let builder = match Builder::new(params).local_private_key(&private) {
            Ok(value) => value,
            Err(_) => {
                scrub(&mut private);
                return Err(ERR_SNOW);
            }
        };
        let handshake = if initiator == 1 {
            builder.build_initiator()
        } else {
            builder.build_responder()
        }
        .map_err(|_| ERR_SNOW);
        scrub(&mut private);
        let handshake = handshake?;
        let mut table = table().lock().map_err(|_| ERR_STATE)?;
        let id = table.next;
        table.next = table.next.wrapping_add(1);
        let session = Session {
            id,
            state: NoiseState::Handshake(handshake),
            local_public: public,
            binding: [0u8; 32],
            remote: [0u8; 32],
            expected,
            failed: false,
        };
        if let Some(slot) = table.slots.iter_mut().find(|entry| entry.is_none()) {
            *slot = Some(session);
        } else {
            table.slots.push(Some(session));
        }
        unsafe { *session_out = id };
        Ok(())
    };
    work().err().unwrap_or(0)
}

enum NoiseState {
    Handshake(HandshakeState),
    Transport(TransportState),
    Invalid,
}

struct Session {
    id: usize,
    state: NoiseState,
    local_public: [u8; 32],
    binding: [u8; 32],
    remote: [u8; 32],
    expected: Option<[u8; 32]>,
    failed: bool,
}

impl Session {
    fn finish(&mut self, handshake: HandshakeState) -> Result<(), i32> {
        let hash = handshake.get_handshake_hash();
        let remote = handshake.get_remote_static().ok_or(ERR_SNOW)?;
        if hash.len() != 32 || remote.len() != 32 {
            self.failed = true;
            self.state = NoiseState::Invalid;
            return Err(ERR_SNOW);
        }
        let remote: [u8; 32] = remote.try_into().map_err(|_| ERR_SNOW)?;
        if let Some(expected) = self.expected {
            let mut difference = 0u8;
            for (left, right) in expected.iter().zip(remote.iter()) {
                difference |= left ^ right;
            }
            if difference != 0 {
                self.failed = true;
                self.state = NoiseState::Invalid;
                return Err(ERR_PIN);
            }
        }
        self.binding.copy_from_slice(hash);
        self.remote = remote;
        match handshake.into_transport_mode() {
            Ok(transport) => {
                self.state = NoiseState::Transport(transport);
                Ok(())
            }
            Err(_) => {
                self.failed = true;
                self.state = NoiseState::Invalid;
                Err(ERR_SNOW)
            }
        }
    }

    fn write(&mut self, plain: &[u8], cipher: &mut [u8]) -> Result<usize, i32> {
        if self.failed {
            return Err(ERR_STATE);
        }
        let state = std::mem::replace(&mut self.state, NoiseState::Invalid);
        let result = match state {
            NoiseState::Handshake(mut handshake) => {
                let count = match handshake.write_message(plain, cipher) {
                    Ok(count) => count,
                    Err(_) => {
                        self.failed = true;
                        return Err(ERR_SNOW);
                    }
                };
                if handshake.is_handshake_finished() {
                    if let Err(code) = self.finish(handshake) {
                        self.failed = true;
                        return Err(code);
                    }
                } else {
                    self.state = NoiseState::Handshake(handshake);
                }
                Ok(count)
            }
            NoiseState::Transport(mut transport) => {
                let count = match transport.write_message(plain, cipher) {
                    Ok(count) => count,
                    Err(_) => {
                        self.failed = true;
                        return Err(ERR_SNOW);
                    }
                };
                self.state = NoiseState::Transport(transport);
                Ok(count)
            }
            NoiseState::Invalid => {
                self.failed = true;
                Err(ERR_STATE)
            }
        };
        if result.is_err() {
            self.failed = true;
        }
        result
    }

    fn read(&mut self, cipher: &[u8], plain: &mut [u8]) -> Result<usize, i32> {
        if self.failed {
            return Err(ERR_STATE);
        }
        let state = std::mem::replace(&mut self.state, NoiseState::Invalid);
        let result = match state {
            NoiseState::Handshake(mut handshake) => {
                let count = match handshake.read_message(cipher, plain) {
                    Ok(count) => count,
                    Err(_) => {
                        self.failed = true;
                        return Err(ERR_SNOW);
                    }
                };
                if handshake.is_handshake_finished() {
                    self.finish(handshake)?;
                } else {
                    self.state = NoiseState::Handshake(handshake);
                }
                Ok(count)
            }
            NoiseState::Transport(mut transport) => {
                let count = match transport.read_message(cipher, plain) {
                    Ok(count) => count,
                    Err(_) => {
                        self.failed = true;
                        return Err(ERR_SNOW);
                    }
                };
                self.state = NoiseState::Transport(transport);
                Ok(count)
            }
            NoiseState::Invalid => {
                self.failed = true;
                Err(ERR_STATE)
            }
        };
        if result.is_err() {
            self.failed = true;
        }
        result
    }
}

struct Table {
    slots: Vec<Option<Session>>,
    next: usize,
}

fn table() -> &'static Mutex<Table> {
    static TABLE: OnceLock<Mutex<Table>> = OnceLock::new();
    TABLE.get_or_init(|| {
        Mutex::new(Table {
            slots: Vec::new(),
            next: 1,
        })
    })
}

fn with_session<T>(
    id: usize,
    action: impl FnOnce(&mut Session) -> Result<T, i32>,
) -> Result<T, i32> {
    let mut table = table().lock().map_err(|_| ERR_STATE)?;
    let session = table
        .slots
        .iter_mut()
        .flatten()
        .find(|session| session.id == id)
        .ok_or(ERR_MISSING)?;
    action(session)
}

/// Start one fresh XX handshake using the vault's library-generated key. Pass
/// `expected` only for a verified reconnect; the actual learned remote static
/// is compared after completion before the session becomes usable.
#[cfg(target_os = "windows")]
#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_new(
    dir_ptr: *const u8,
    dir_len: usize,
    handle_ptr: *const u8,
    handle_len: usize,
    initiator: i32,
    expected_ptr: *const u8,
    session_out: *mut usize,
) -> i32 {
    let work = || -> Result<(), i32> {
        let dir = path_from(dir_ptr, dir_len)?;
        if session_out.is_null() || (initiator != 0 && initiator != 1) {
            return Err(ERR_ARG);
        }
        let supplied =
            std::str::from_utf8(input(handle_ptr, handle_len)?).map_err(|_| ERR_ARG)?;
        let (mut private, public) = load_identity(&dir)?;
        if supplied != handle_for(&public) {
            scrub(&mut private);
            return Err(ERR_ARG);
        }
        let expected = if expected_ptr.is_null() {
            None
        } else {
            let bytes = unsafe { slice::from_raw_parts(expected_ptr, 32) };
            match bytes.try_into() {
                Ok(value) => Some(value),
                Err(_) => {
                    scrub(&mut private);
                    return Err(ERR_ARG);
                }
            }
        };
        let params = match params() {
            Ok(value) => value,
            Err(code) => {
                scrub(&mut private);
                return Err(code);
            }
        };
        let builder = match Builder::new(params).local_private_key(&private) {
            Ok(value) => value,
            Err(_) => {
                scrub(&mut private);
                return Err(ERR_SNOW);
            }
        };
        let handshake = if initiator == 1 {
            builder.build_initiator()
        } else {
            builder.build_responder()
        }
        .map_err(|_| ERR_SNOW);
        scrub(&mut private);
        let handshake = handshake?;
        let mut table = table().lock().map_err(|_| ERR_STATE)?;
        let id = table.next;
        table.next = table.next.wrapping_add(1);
        let session = Session {
            id,
            state: NoiseState::Handshake(handshake),
            local_public: public,
            binding: [0u8; 32],
            remote: [0u8; 32],
            expected,
            failed: false,
        };
        if let Some(slot) = table.slots.iter_mut().find(|entry| entry.is_none()) {
            *slot = Some(session);
        } else {
            table.slots.push(Some(session));
        }
        unsafe { *session_out = id };
        Ok(())
    };
    work().err().unwrap_or(0)
}

#[cfg(not(target_os = "windows"))]
#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_new(
    _dir_ptr: *const u8,
    _dir_len: usize,
    _handle_ptr: *const u8,
    _handle_len: usize,
    _initiator: i32,
    _expected_ptr: *const u8,
    _session_out: *mut usize,
) -> i32 {
    ERR_STORE
}

#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_write(
    id: usize,
    plain_ptr: *const u8,
    plain_len: usize,
    cipher_ptr: *mut u8,
    cipher_cap: usize,
    written: *mut usize,
) -> i32 {
    let work = || -> Result<(), i32> {
        let plain = input(plain_ptr, plain_len)?;
        let cipher = output(cipher_ptr, cipher_cap)?;
        if written.is_null() {
            return Err(ERR_ARG);
        }
        let count = with_session(id, |session| session.write(plain, cipher))?;
        unsafe { *written = count };
        Ok(())
    };
    work().err().unwrap_or(0)
}

#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_read(
    id: usize,
    cipher_ptr: *const u8,
    cipher_len: usize,
    plain_ptr: *mut u8,
    plain_cap: usize,
    read: *mut usize,
) -> i32 {
    let work = || -> Result<(), i32> {
        let cipher = input(cipher_ptr, cipher_len)?;
        let plain = output(plain_ptr, plain_cap)?;
        if read.is_null() {
            return Err(ERR_ARG);
        }
        let count = with_session(id, |session| session.read(cipher, plain))?;
        unsafe { *read = count };
        Ok(())
    };
    work().err().unwrap_or(0)
}

/// Copy the full frozen 32-byte hash and actual learned remote key once the
/// handshake has completed. Before completion this returns ERR_STATE.
#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_binding(
    id: usize,
    binding_ptr: *mut u8,
    remote_ptr: *mut u8,
    finished: *mut i32,
) -> i32 {
    let work = || -> Result<(), i32> {
        if binding_ptr.is_null() || remote_ptr.is_null() || finished.is_null() {
            return Err(ERR_ARG);
        }
        with_session(id, |session| {
            if session.failed {
                return Err(ERR_STATE);
            }
            let complete = matches!(session.state, NoiseState::Transport(_));
            unsafe {
                *finished = i32::from(complete);
                if complete {
                    ptr::copy_nonoverlapping(session.binding.as_ptr(), binding_ptr, 32);
                    ptr::copy_nonoverlapping(session.remote.as_ptr(), remote_ptr, 32);
                }
            }
            Ok(())
        })
    };
    work().err().unwrap_or(0)
}

#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_public_key(id: usize, public_ptr: *mut u8) -> i32 {
    let work = || -> Result<(), i32> {
        if public_ptr.is_null() {
            return Err(ERR_ARG);
        }
        with_session(id, |session| {
            unsafe { ptr::copy_nonoverlapping(session.local_public.as_ptr(), public_ptr, 32) };
            Ok(())
        })
    };
    work().err().unwrap_or(0)
}

#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_is_active(id: usize) -> i32 {
    match with_session(id, |session| Ok((!session.failed) as i32)) {
        Ok(active) => active,
        Err(_) => 0,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn circalog_session_close(id: usize) -> i32 {
    let work = || -> Result<(), i32> {
        let mut table = table().lock().map_err(|_| ERR_STATE)?;
        let index = table
            .slots
            .iter()
            .position(|entry| entry.as_ref().is_some_and(|session| session.id == id))
            .ok_or(ERR_MISSING)?;
        table.slots[index] = None;
        Ok(())
    };
    work().err().unwrap_or(0)
}
