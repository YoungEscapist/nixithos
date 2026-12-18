use std::{
    collections::{BTreeMap, HashMap, HashSet},
    fs,
    net::{IpAddr, Ipv4Addr},
    path::Path,
    process::Command,
};

use ratatui::widgets::Paragraph;
use zbus::{
    blocking::Connection,
    zvariant::{OwnedObjectPath, Value},
};
use zeroize::Zeroizing;

use crate::ui::{Choice, Field, Nav, Result, Ui, section};

#[derive(Default)]
pub struct Network {
    pub online: bool,
    kept: HashSet<String>,
}

#[derive(Default)]
struct Scan {
    ethernet: Vec<String>,
    wifi: bool,
    connected: Vec<String>,
    visible: Vec<AccessPoint>,
}

struct AccessPoint {
    ssid: String,
    signal: u8,
    security: Security,
    active: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Security {
    Open,
    Wpa,
    Wpa3,
    Eap,
    Wep,
}

const SECURITY: &[&str] = &[
    "Open",
    "WPA/WPA2 Personal",
    "WPA3 Personal",
    "WPA Enterprise",
    "WEP",
];
const EAP: &[&str] = &["peap", "ttls", "pwd"];
const INNER_AUTH: &[&str] = &["mschapv2", "pap", "gtc", "md5"];

impl Security {
    fn index(self) -> usize {
        self as usize
    }
    fn parse(value: &str) -> Self {
        if value.contains("802.1X") {
            Self::Eap
        } else if value.contains("WPA2") || value.contains("WPA1") {
            Self::Wpa
        } else if value.contains("WPA3") {
            Self::Wpa3
        } else if value.contains("WEP") {
            Self::Wep
        } else {
            Self::Open
        }
    }
}

fn nmcli(args: &[&str]) -> Result<String> {
    let output = Command::new("nmcli")
        .args(args)
        .env("LC_ALL", "C")
        .output()?;
    if !output.status.success() {
        let message = String::from_utf8_lossy(&output.stderr);
        return Err(message.trim().to_owned().into());
    }
    Ok(String::from_utf8(output.stdout)?)
}

fn fields(line: &str) -> Vec<String> {
    let mut fields = vec![String::new()];
    let mut escaped = false;
    for c in line.chars() {
        if c == ':' && !escaped {
            fields.push(String::new());
        } else if c == '\\' && !escaped {
            escaped = true;
            continue;
        } else if !c.is_control() {
            fields.last_mut().expect("at least one field").push(c);
        }
        escaped = false;
    }
    fields
}

impl Scan {
    fn run(rescan: bool) -> Result<Self> {
        let mut scan = Self::default();
        for row in nmcli(&["--wait", "5", "-t", "-f", "DEVICE,TYPE,STATE", "device"])?.lines() {
            let f = fields(row);
            let [device, kind, state] = f.as_slice() else {
                continue;
            };
            match kind.as_str() {
                "ethernet" => scan.ethernet.push(device.clone()),
                "wifi" => scan.wifi = true,
                _ => continue,
            }
            if state == "connected" {
                scan.connected.push(device.clone());
            }
        }
        if scan.wifi {
            let mut networks: BTreeMap<String, AccessPoint> = BTreeMap::new();
            for row in nmcli(&[
                "--wait",
                "12",
                "-t",
                "-f",
                "IN-USE,SIGNAL,SECURITY,SSID",
                "device",
                "wifi",
                "list",
                "--rescan",
                if rescan { "yes" } else { "auto" },
            ])?
            .lines()
            {
                let f = fields(row);
                let [active, signal, security, ssid] = f.as_slice() else {
                    continue;
                };
                if ssid.is_empty() {
                    continue;
                }
                let point = AccessPoint {
                    ssid: ssid.clone(),
                    signal: signal.parse().unwrap_or(0),
                    security: Security::parse(security),
                    active: active == "*",
                };
                let existing = networks.entry(ssid.clone()).or_insert_with(|| AccessPoint {
                    ssid: point.ssid.clone(),
                    signal: 0,
                    security: point.security,
                    active: false,
                });
                if point.active || (!existing.active && point.signal > existing.signal) {
                    *existing = point;
                }
            }
            scan.visible = networks.into_values().collect();
            scan.visible
                .sort_by_key(|ap| (std::cmp::Reverse(ap.active), std::cmp::Reverse(ap.signal)));
        }
        Ok(scan)
    }
}

#[derive(Clone, Copy)]
enum Action<'a> {
    Continue,
    Wifi(&'a AccessPoint),
    Hidden,
    Wired(&'a str),
    Pppoe,
    Rescan,
}

enum Medium<'a> {
    Wifi {
        hidden: bool,
        point: Option<&'a AccessPoint>,
    },
    Wired(&'a str),
    Pppoe(&'a str),
}

impl Network {
    pub fn screen(
        &mut self,
        ui: &mut Ui,
        standalone: bool,
        dry: bool,
    ) -> Result<std::result::Result<(), Nav>> {
        let l = ui.lang;
        let title = l.t("Network", "Сеть");
        let mut rescan = false;
        loop {
            let blank = Scan::default();
            let scanned = if dry { Ok(blank) } else { Scan::run(rescan) };
            rescan = false;
            self.online = false;
            let (intro, scan) = match scanned {
                Ok(scan) if !dry => {
                    let connected = !scan.connected.is_empty();
                    self.online = connected
                        && nmcli(&["--wait", "6", "networking", "connectivity", "check"])
                            .map_or(connected, |value| {
                                matches!(value.trim(), "full" | "limited" | "unknown")
                            });
                    let text = if connected {
                        format!(
                            "{} {}",
                            l.t("Connected:", "Подключено:"),
                            scan.connected.join(", ")
                        )
                    } else {
                        l.t(
                            "Choose a connection or continue offline.",
                            "Выберите сеть или продолжите без сети.",
                        )
                        .into()
                    };
                    (text, scan)
                }
                Ok(scan) => (
                    l.t(
                        "Dry run. Live network settings will be skipped.",
                        "Пробный запуск. Настройки сети пропущены.",
                    )
                    .into(),
                    scan,
                ),
                Err(error) => (
                    format!(
                        "{}\n{error}",
                        l.t(
                            "NetworkManager is unavailable. F2 opens a shell.",
                            "NetworkManager недоступен. F2 открывает консоль."
                        )
                    ),
                    Scan::default(),
                ),
            };
            let mut actions = vec![(l.t("Continue", "Продолжить").to_owned(), Action::Continue)];
            if standalone {
                actions[0].0 = l.t("Exit", "Выход").into();
            }
            for access_point in &scan.visible {
                let label = format!(
                    "{}{}  {}%  {}",
                    if access_point.active { "✓ " } else { "" },
                    access_point.ssid,
                    access_point.signal,
                    SECURITY[access_point.security.index()]
                );
                actions.push((label, Action::Wifi(access_point)));
            }
            if scan.wifi {
                actions.push((
                    l.t("Hidden Wi-Fi network", "Скрытая сеть Wi-Fi").into(),
                    Action::Hidden,
                ));
            }
            for interface in &scan.ethernet {
                let label = format!(
                    "{} · {interface}",
                    l.t("Wired connection", "Проводное подключение")
                );
                actions.push((label, Action::Wired(interface)));
            }
            if !scan.ethernet.is_empty() {
                actions.push(("PPPoE".into(), Action::Pppoe));
            }
            if !dry {
                actions.push((l.t("Scan again", "Повторить поиск").into(), Action::Rescan));
            }
            let items: Vec<_> = actions
                .iter()
                .map(|(label, _)| Choice::from(label.as_str()))
                .collect();
            let action = match ui.menu(title, &intro, &items, 0)? {
                Ok(index) => actions[index].1,
                Err(nav) => return Ok(Err(nav)),
            };
            let medium = match action {
                Action::Continue => return Ok(Ok(())),
                Action::Rescan => {
                    rescan = true;
                    continue;
                }
                Action::Wifi(point) => Medium::Wifi {
                    hidden: false,
                    point: Some(point),
                },
                Action::Hidden => Medium::Wifi {
                    hidden: true,
                    point: None,
                },
                Action::Wired(device) => Medium::Wired(device),
                Action::Pppoe => {
                    let devices: Vec<_> = scan
                        .ethernet
                        .iter()
                        .map(|dev| Choice::from(dev.as_str()))
                        .collect();
                    match ui.menu(l.t("PPPoE interface", "Интерфейс PPPoE"), "", &devices, 0)?
                    {
                        Ok(i) => Medium::Pppoe(&scan.ethernet[i]),
                        Err(Nav::Back) => continue,
                        Err(nav) => return Ok(Err(nav)),
                    }
                }
            };
            match self.configure(ui, medium, standalone)? {
                Ok(()) | Err(Nav::Back) => {}
                Err(nav) => return Ok(Err(nav)),
            }
        }
    }

    pub fn kept_files(&self) -> String {
        if self.kept.is_empty() {
            return String::new();
        }
        let output = nmcli(&[
            "--wait",
            "5",
            "-t",
            "-f",
            "UUID,FILENAME",
            "connection",
            "show",
        ])
        .unwrap_or_default();
        let directory = Path::new("/etc/NetworkManager/system-connections");
        let profiles = output.lines().filter_map(|line| {
            let f = fields(line);
            let [id, file] = f.try_into().ok()?;
            (self.kept.contains(&id) && Path::new(&file).parent() == Some(directory))
                .then_some(file)
        });
        let mut files = Vec::new();
        for profile in profiles {
            // NetworkManager can store an embedded CA alongside its keyfile.
            if let Ok(contents) = fs::read_to_string(&profile) {
                let contents = Zeroizing::new(contents);
                for value in contents
                    .lines()
                    .filter_map(|line| line.strip_prefix("ca-cert="))
                {
                    let path = directory.join(value.strip_prefix("file://").unwrap_or(value));
                    if path.parent() == Some(directory)
                        && path
                            .extension()
                            .is_some_and(|ext| ext == "pem" || ext == "der")
                        && fs::symlink_metadata(&path).is_ok_and(|meta| meta.is_file())
                    {
                        files.push(path.to_string_lossy().into_owned());
                    }
                }
            }
            files.push(profile);
        }
        files.sort_unstable();
        files.dedup();
        files.join("\n")
    }

    fn configure(
        &mut self,
        ui: &mut Ui,
        medium: Medium<'_>,
        standalone: bool,
    ) -> Result<std::result::Result<(), Nav>> {
        let lang = ui.lang;
        let title = lang.t("Connection settings", "Настройки подключения");
        let yes_no = [lang.t("No", "Нет"), lang.t("Yes", "Да")];
        let mut profile = Profile::default();
        match medium {
            Medium::Wifi { hidden, point } => {
                profile.hidden = hidden;
                let mut options = [
                    Field::text(
                        lang.t("Network name (SSID)", "Имя сети (SSID)"),
                        point.map_or("", |ap| &ap.ssid),
                    ),
                    Field::options(
                        lang.t("Security", "Защита"),
                        SECURITY,
                        point.map_or(1, |ap| ap.security.index()),
                    ),
                ];
                let nav = ui.form(title, "", &mut options, |f| {
                    (f[0].value.is_empty() || f[0].value.len() > 32).then(|| {
                        lang.t(
                            "Enter an SSID of 1 to 32 bytes.",
                            "Введите SSID длиной от 1 до 32 байт.",
                        )
                        .into()
                    })
                })?;
                if let Err(nav) = nav {
                    return Ok(Err(nav));
                }
                let [ssid, security] = options;
                profile.ssid = ssid.value.to_string();
                profile.name.clone_from(&profile.ssid);
                profile.security = Some(
                    [
                        Security::Open,
                        Security::Wpa,
                        Security::Wpa3,
                        Security::Eap,
                        Security::Wep,
                    ][security.selected],
                );
            }
            Medium::Wired(interface) => {
                profile.name = format!("NixithOS Ethernet ({interface})");
                profile.interface = interface.into();
            }
            Medium::Pppoe(interface) => {
                profile.name = format!("NixithOS PPPoE ({interface})");
                profile.interface = interface.into();
                profile.pppoe = true;
            }
        }

        let credentials = profile.pppoe || profile.security == Some(Security::Eap);
        if credentials {
            let mut login = [
                Field::text(lang.t("Login or identity", "Логин"), ""),
                Field::secret(lang.t("Password", "Пароль"), ""),
            ];
            if let Err(nav) = ui.form(title, "", &mut login, |f| {
                f[0].value.trim().is_empty().then(|| {
                    lang.t("Enter the supplied login.", "Введите выданный вам логин.")
                        .into()
                })
            })? {
                return Ok(Err(nav));
            }
            let [login, password] = login;
            profile.login = login.value.to_string();
            profile.password = password.value;
        } else if let Some(Security::Wpa | Security::Wpa3 | Security::Wep) = profile.security {
            let mut secret = [Field::secret(lang.t("Wi-Fi password", "Пароль Wi-Fi"), "")];
            if let Err(nav) = ui.form(title, &profile.name, &mut secret, |f| {
                let pw = &f[0].value;
                let n = pw.len();
                let hex = pw.bytes().all(|c| c.is_ascii_hexdigit());
                let valid = match profile.security {
                    Some(Security::Wep) => matches!(n, 5 | 13) || (hex && matches!(n, 10 | 26)),
                    Some(Security::Wpa3) => (1..=63).contains(&n),
                    _ => (8..=63).contains(&n) || (n == 64 && hex),
                };
                (!valid).then(|| {
                    lang.t(
                        "Enter a key matching the network's security type.",
                        "Введите ключ, подходящий для выбранного типа защиты.",
                    )
                    .into()
                })
            })? {
                return Ok(Err(nav));
            }
            let [secret] = secret;
            profile.password = secret.value;
        }

        if profile.security == Some(Security::Eap) {
            let items: Vec<_> = EAP.iter().map(|method| Choice::from(*method)).collect();
            profile.eap = match ui.menu(lang.t("EAP method", "Метод EAP"), "", &items, 0)? {
                Ok(index) => EAP[index],
                Err(nav) => return Ok(Err(nav)),
            };
            if profile.eap != "pwd" {
                let mut auth = [
                    Field::options(
                        lang.t("Inner authentication", "Внутренняя аутентификация"),
                        INNER_AUTH,
                        0,
                    ),
                    Field::text(lang.t("Server domain suffix", "Домен сервера"), ""),
                    Field::text(
                        lang.t(
                            "CA certificate path (optional)",
                            "Путь к сертификату CA (необязательно)",
                        ),
                        "",
                    ),
                    Field::text(
                        lang.t(
                            "Anonymous identity (optional)",
                            "Анонимный логин (необязательно)",
                        ),
                        "",
                    ),
                ];
                let intro = lang.t("Use the domain provided by your network administrator. System trust is used if no CA file is given.",
                    "Укажите домен, выданный администратором. Без файла CA используется системное хранилище.");
                if let Err(nav) = ui.form(title, intro, &mut auth, |f| {
                    if f[1].value.is_empty() {
                        Some(
                            lang.t(
                                "Enter the expected server domain.",
                                "Введите ожидаемый домен сервера.",
                            )
                            .into(),
                        )
                    } else if !f[2].value.is_empty() && !Path::new(f[2].value.as_str()).is_file() {
                        Some(
                            lang.t(
                                "The CA certificate file could not be found.",
                                "Файл сертификата CA не найден.",
                            )
                            .into(),
                        )
                    } else {
                        None
                    }
                })? {
                    return Ok(Err(nav));
                }
                let [inner, domain, ca, anonymous] = auth;
                profile.inner = INNER_AUTH[inner.selected];
                profile.domain = domain.value.to_string();
                if !ca.value.is_empty() {
                    profile.ca = fs::read(ca.value.as_str())?;
                }
                profile.anonymous = anonymous.value.to_string();
            }
        }
        let mut settings = [
            Field::options(
                lang.t("Advanced settings", "Дополнительные настройки"),
                &yes_no,
                0,
            ),
            Field::options(
                lang.t(
                    "Copy profile to installed system",
                    "Скопировать профиль в установленную систему",
                ),
                &yes_no,
                1,
            ),
        ];
        let visible = if standalone { 1 } else { 2 };
        if let Err(nav) = ui.form(title, &profile.name, &mut settings[..visible], |_| None)? {
            return Ok(Err(nav));
        }
        if settings[0].selected == 1
            && let Err(nav) = profile.advanced(ui)?
        {
            return Ok(Err(nav));
        }

        let message = format!(
            "{} {}",
            lang.t("Connecting to", "Подключение к"),
            profile.name
        );
        ui.draw("", |frame, area| {
            let area = section(frame, area, title, "");
            frame.render_widget(Paragraph::new(message), area);
        })?;
        match profile.connect() {
            Ok(uuid) => {
                if !standalone && settings[1].selected == 1 {
                    self.kept.insert(uuid);
                }
            }
            Err(error) => {
                let mut message = error.to_string();
                if !profile.password.is_empty() {
                    message = message.replace(profile.password.as_str(), "••••");
                }
                ui.info(title, &message)?;
            }
        }
        Ok(Ok(()))
    }
}

#[derive(Default)]
struct Profile {
    name: String,
    interface: String,
    ssid: String,
    hidden: bool,
    security: Option<Security>,
    pppoe: bool,
    login: String,
    password: Zeroizing<String>,
    eap: &'static str,
    inner: &'static str,
    domain: String,
    ca: Vec<u8>,
    anonymous: String,
    address: Option<(Ipv4Addr, u32)>,
    gateway: String,
    dns: String,
    mac: String,
    service: String,
}

fn ipv4_address(value: &str) -> Option<(Ipv4Addr, u32)> {
    let (address, prefix) = value.split_once('/').unwrap_or((value, "24"));
    let prefix = prefix.parse::<u32>().ok()?;
    (prefix <= 32).then_some((address.parse().ok()?, prefix))
}

impl Profile {
    fn advanced(&mut self, ui: &mut Ui) -> Result<std::result::Result<(), Nav>> {
        let lang = ui.lang;
        let mut options = [
            Field::text(lang.t("IPv4 address (CIDR)", "Адрес IPv4 (CIDR)"), ""),
            Field::text(lang.t("IPv4 gateway", "Шлюз IPv4"), ""),
            Field::text(lang.t("DNS servers", "DNS-серверы"), ""),
            Field::text(lang.t("Cloned MAC address", "Подменный MAC"), ""),
            Field::text(lang.t("PPPoE service", "Служба PPPoE"), ""),
        ];
        let range = if self.pppoe { 2..5 } else { 0..4 };
        let nav = ui.form(lang.t("Advanced network settings", "Дополнительные настройки сети"),
            lang.t("Leave the address empty for automatic addressing. Separate DNS servers with spaces.",
                "Пустой адрес означает автоматическую настройку. Разделяйте DNS-серверы пробелами."),
            &mut options[range], |f| {
                let n = if self.pppoe { 0 } else { 2 };
                if !self.pppoe && !f[0].value.is_empty() && ipv4_address(&f[0].value).is_none() {
                    Some(lang.t("Enter an IPv4 address such as 192.168.1.50/24.", "Введите IPv4-адрес, например 192.168.1.50/24.").into())
                } else if !self.pppoe && !f[1].value.is_empty() && (f[0].value.is_empty() || f[1].value.parse::<Ipv4Addr>().is_err()) {
                    Some(lang.t("Provide a static IPv4 address and a valid IPv4 gateway.", "Задайте статический IPv4-адрес и корректный шлюз.").into())
                } else if f[n].value.split(|c: char| c == ',' || c.is_whitespace()).filter(|s| !s.is_empty()).any(|s| s.parse::<IpAddr>().is_err()) {
                    Some(lang.t("DNS servers must be IP addresses.", "Введите IP-адреса DNS-серверов.").into())
                } else if !valid_mac(&f[n + 1].value) {
                    Some(lang.t("Enter six hexadecimal MAC pairs, random or stable.", "Введите шесть шестнадцатеричных пар, random или stable.").into())
                } else { None }
            })?;
        if nav.is_ok() {
            let [address, gateway, dns, mac, service] = options;
            self.address = ipv4_address(&address.value);
            self.gateway = gateway.value.to_string();
            self.dns = dns.value.to_string();
            self.mac = mac.value.replace('-', ":");
            self.service = service.value.to_string();
        }
        Ok(nav)
    }

    fn connect(&self) -> Result<String> {
        let uuid = fs::read_to_string("/proc/sys/kernel/random/uuid")?
            .trim()
            .to_owned();
        let dbus = Connection::system()?;
        let settings = zbus::blocking::Proxy::new(
            &dbus,
            "org.freedesktop.NetworkManager",
            "/org/freedesktop/NetworkManager/Settings",
            "org.freedesktop.NetworkManager.Settings",
        )?;

        let _: OwnedObjectPath = settings.call("AddConnection", &(self.settings(&uuid),))?;
        let activate = nmcli(&["--wait", "45", "connection", "up", "uuid", &uuid]);
        if let Err(error) = activate {
            let _ = nmcli(&["--wait", "5", "connection", "delete", "uuid", &uuid]);
            return Err(error);
        }
        Ok(uuid)
    }

    fn settings<'a>(&'a self, uuid: &'a str) -> HashMap<&'a str, HashMap<&'a str, Value<'a>>> {
        let kind = if self.security.is_some() {
            "802-11-wireless"
        } else if self.pppoe {
            "pppoe"
        } else {
            "802-3-ethernet"
        };
        let mut con = HashMap::from([
            ("id", Value::from(self.name.as_str())),
            ("uuid", Value::from(uuid)),
            ("type", Value::from(kind)),
        ]);
        if !self.interface.is_empty() {
            con.insert("interface-name", Value::from(self.interface.as_str()));
        }
        let mut groups = HashMap::from([("connection", con)]);
        if let Some(security) = self.security {
            let mut wifi = HashMap::from([
                ("ssid", Value::from(self.ssid.as_bytes().to_vec())),
                ("mode", Value::from("infrastructure")),
                ("hidden", Value::from(self.hidden)),
            ]);
            if !self.mac.is_empty() {
                wifi.insert("assigned-mac-address", Value::from(self.mac.as_str()));
            }
            groups.insert("802-11-wireless", wifi);
            if security != Security::Open {
                let method = match security {
                    Security::Wpa => "wpa-psk",
                    Security::Wpa3 => "sae",
                    Security::Eap => "wpa-eap",
                    Security::Wep => "none",
                    Security::Open => unreachable!(),
                };
                let mut secret = HashMap::from([("key-mgmt", Value::from(method))]);
                match security {
                    Security::Wpa | Security::Wpa3 => {
                        secret.insert("psk", Value::from(self.password.as_str()));
                    }
                    Security::Wep => {
                        secret.insert("wep-key0", Value::from(self.password.as_str()));
                        secret.insert("wep-key-type", Value::from(1_u32));
                    }
                    Security::Eap => {
                        let mut eap = HashMap::from([
                            ("eap", Value::from(vec![self.eap])),
                            ("identity", Value::from(self.login.as_str())),
                            ("password", Value::from(self.password.as_str())),
                        ]);
                        if self.eap != "pwd" {
                            eap.insert("phase2-auth", Value::from(self.inner));
                            eap.insert("domain-suffix-match", Value::from(self.domain.as_str()));
                            if self.ca.is_empty() {
                                eap.insert("system-ca-certs", Value::from(true));
                            } else {
                                eap.insert("ca-cert", Value::from(self.ca.clone()));
                            }
                            if !self.anonymous.is_empty() {
                                eap.insert(
                                    "anonymous-identity",
                                    Value::from(self.anonymous.as_str()),
                                );
                            }
                        }
                        groups.insert("802-1x", eap);
                    }
                    Security::Open => {}
                }
                groups.insert("802-11-wireless-security", secret);
            }
        } else {
            let mut ethernet = HashMap::new();
            if !self.mac.is_empty() {
                ethernet.insert("assigned-mac-address", Value::from(self.mac.as_str()));
            }
            groups.insert("802-3-ethernet", ethernet);
            if self.pppoe {
                let mut pppoe = HashMap::from([
                    ("username", Value::from(self.login.as_str())),
                    ("password", Value::from(self.password.as_str())),
                    ("parent", Value::from(self.interface.as_str())),
                ]);
                if !self.service.is_empty() {
                    pppoe.insert("service", Value::from(self.service.as_str()));
                }
                groups.insert("pppoe", pppoe);
            }
        }
        let mut ipv4 = HashMap::from([(
            "method",
            Value::from(if self.address.is_some() {
                "manual"
            } else {
                "auto"
            }),
        )]);
        if let Some((address, prefix)) = self.address {
            ipv4.insert(
                "address-data",
                Value::from(vec![HashMap::from([
                    ("address", Value::from(address.to_string())),
                    ("prefix", Value::from(prefix)),
                ])]),
            );
            if !self.gateway.is_empty() {
                ipv4.insert("gateway", Value::from(self.gateway.as_str()));
            }
        }
        let dns: Vec<_> = self
            .dns
            .split(|c: char| c == ',' || c.is_whitespace())
            .filter_map(|entry| entry.parse::<IpAddr>().ok())
            .collect();
        let mut ipv6 = HashMap::from([("method", Value::from("auto"))]);
        for (v6, group) in [(false, &mut ipv4), (true, &mut ipv6)] {
            let addresses: Vec<_> = dns
                .iter()
                .filter(|ip| ip.is_ipv6() == v6)
                .map(ToString::to_string)
                .collect();
            if !addresses.is_empty() {
                group.insert("dns-data", Value::from(addresses));
                group.insert("ignore-auto-dns", Value::from(true));
            }
        }
        groups.insert("ipv4", ipv4);
        groups.insert("ipv6", ipv6);
        groups
    }
}

fn valid_mac(value: &str) -> bool {
    if matches!(value, "" | "random" | "stable" | "preserve" | "permanent") {
        return true;
    }
    let parts: Vec<_> = value.split([':', '-']).collect();
    parts.len() == 6
        && parts
            .iter()
            .all(|part| part.len() == 2 && part.bytes().all(|c| c.is_ascii_hexdigit()))
}
