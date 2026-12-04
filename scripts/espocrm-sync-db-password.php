<?php
$path = '/var/www/html/data/config-internal.php';
$config = include $path;
$envPassword = getenv('ESPOCRM_DATABASE_PASSWORD');
if ($envPassword === false || $envPassword === '') {
    fwrite(STDERR, "env_password_missing\n");
    exit(1);
}
if (($config['database']['password'] ?? '') !== $envPassword) {
    $config['database']['password'] = $envPassword;
    if (file_put_contents($path, "<?php\nreturn " . var_export($config, true) . ";\n") === false) {
        fwrite(STDERR, "config_write_failed\n");
        exit(1);
    }
    fwrite(STDERR, "config_password_updated=yes\n");
    exit(2);
}
fwrite(STDERR, "config_matches_env=yes\n");
