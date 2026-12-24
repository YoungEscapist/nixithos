# The installer, module, shells and offline index share this catalogue.
# Each entry maps a nixpkgs attribute to a command on the user's PATH.
{
  access = {
    en = "Access and isolation";
    ru = "Права и изоляция";
    hint_en = "Review file permissions, run isolated applications and check access rules.";
    hint_ru = "Проверьте права на файлы и правила доступа. Запускайте приложения в изоляции.";
    tools = {
      acl = "getfacl";
      attr = "getfattr";
      bubblewrap = "bwrap";
      libcap = "getcap";
      open-policy-agent = "opa";
    };
  };
  archives = {
    en = "Archives";
    ru = "Архивы";
    hint_en = "List archive contents and check that compressed files are readable.";
    hint_ru = "Посмотрите содержимое архива и проверьте, что сжатые файлы читаются.";
    tools = {
      _7zz = "7zz";
      brotli = "brotli";
      cpio = "cpio";
      libarchive = "bsdtar";
      lz4 = "lz4";
      unzip = "unzip";
      zip = "zip";
      zstd = "zstd";
    };
  };
  backup = {
    en = "Backup and restore";
    ru = "Резервные копии";
    hint_en = "Create encrypted copies, keep earlier versions and restore damaged files.";
    hint_ru = "Создавайте зашифрованные копии, храните версии и восстанавливайте файлы.";
    tools = {
      age = "age";
      borgbackup = "borg";
      par2cmdline-turbo = "par2";
      rdiff-backup = "rdiff-backup";
      restic = "restic";
      rsync = "rsync";
    };
  };
  data = {
    en = "Structured data";
    ru = "Данные и таблицы";
    hint_en = "Filter JSON, YAML and XML events. Query local tables with SQL.";
    hint_ru = "Отберите события из JSON, YAML и XML. Выполните SQL-запросы к локальным таблицам.";
    tools = {
      duckdb = "duckdb";
      gron = "gron";
      jc = "jc";
      jq = "jq";
      miller = "mlr";
      sqlite = "sqlite3";
      xmlstarlet = "xmlstarlet";
      yq-go = "yq";
    };
  };
  detection = {
    en = "Detection and events";
    ru = "События и сигнатуры";
    hint_en = "Match local rules and track file changes. Supply your own ClamAV database.";
    hint_ru = "Отслеживайте изменения файлов и проверяйте их по правилам. База ClamAV нужна отдельно.";
    tools = {
      aide = "aide";
      audit = "ausearch";
      clamav = "clamscan";
      fswatch = "fswatch";
      inotify-tools = "inotifywait";
      yara = "yara";
    };
  };
  files = {
    en = "Files and metadata";
    ru = "Файлы и метаданные";
    hint_en = "Identify file formats and inspect metadata in photos, media and PDFs.";
    hint_ru = "Определите формат файла, изучите метаданные фотографий, видео и PDF.";
    tools = {
      exiftool = "exiftool";
      exiv2 = "exiv2";
      fd = "fd";
      file = "file";
      jpeginfo = "jpeginfo";
      mediainfo = "mediainfo";
      pngcheck = "pngcheck";
      poppler-utils = "pdfinfo";
      qpdf = "qpdf";
    };
  };
  integrity = {
    en = "File integrity";
    ru = "Целостность файлов";
    hint_en = "Compare versions, calculate checksums and verify signatures.";
    hint_ru = "Сравнивайте версии, рассчитывайте контрольные суммы и проверяйте подписи.";
    tools = {
      b3sum = "b3sum";
      difftastic = "difft";
      fsverity-utils = "fsverity";
      hashdeep = "hashdeep";
      minisign = "minisign";
      rhash = "rhash";
    };
  };
  logs = {
    en = "Logs and reports";
    ru = "Журналы и отчёты";
    hint_en = "Search event logs, group entries and generate local reports.";
    hint_ru = "Ищите события в журналах, группируйте записи и составляйте отчёты.";
    tools = {
      angle-grinder = "agrind";
      bat = "bat";
      goaccess = "goaccess";
      lnav = "lnav";
      multitail = "multitail";
      ripgrep = "rg";
      tailspin = "tspin";
    };
  };
  packages = {
    en = "Software inventory";
    ru = "Учёт программ";
    hint_en = "List software components, compare Nix builds and review licences.";
    hint_ru = "Составьте перечень компонентов программ, сравните сборки Nix и проверьте лицензии.";
    tools = {
      cosign = "cosign";
      nix-diff = "nix-diff";
      nix-tree = "nix-tree";
      nvd = "nvd";
      reuse = "reuse";
      syft = "syft";
    };
  };
  recovery = {
    en = "Disk images";
    ru = "Образы дисков";
    hint_en = "Work on disk image copies. Read FAT, ext, SquashFS and EROFS filesystems.";
    hint_ru = "Работайте с копиями образов дисков. Читайте FAT, ext, SquashFS и EROFS.";
    tools = {
      ddrescue = "ddrescue";
      e2tools = "e2ls";
      erofs-utils = "dump.erofs";
      mtools = "mdir";
      squashfsTools = "unsquashfs";
      testdisk = "testdisk";
    };
  };
  system = {
    en = "Processes and I/O";
    ru = "Процессы и диск";
    hint_en = "View processes, open files, memory use and disk activity.";
    hint_ru = "Наблюдайте за процессами, открытыми файлами, расходом памяти и нагрузкой на диск.";
    tools = {
      duf = "duf";
      htop = "htop";
      lsof = "lsof";
      ncdu = "ncdu";
      procs = "procs";
      psmisc = "pstree";
      smemstat = "smemstat";
      sysstat = "pidstat";
    };
  };
}
