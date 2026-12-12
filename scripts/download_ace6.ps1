$url = 'https://gauss-compota-c-cn.allawnfs.com/remove-ea2918ac615e0dad1abd10be5c5909e0/g-10eab6008d5642cf42abd2aa41f847cb/component-ota/26/11/06/613af8fde61a4400849aa7875a662783.zip?sign=5f3b3613a8cc6c522938f64f4f9c66d4&t=6b1b080f&AWSAccessKeyId=ayjy7KyLVHvDqDax6_KqJgtBeORTJARg9MSGiL66&Expires=1796935447&Signature=iH5xvqp6rjDnK%2FkZ3iZ9vhwyhfw%3D'
$out = 'E:\museeee\PLQ110_17.0.1.200_CN01_full_ota.zip'
curl.exe -L --retry 5 --retry-delay 10 -C - -o $out $url
if ($LASTEXITCODE -eq 0) {
  $hash = (Get-FileHash $out -Algorithm MD5).Hash.ToLower()
  "DONE md5=$hash" | Out-File 'E:\museeee\ace6_download_done.txt' -Encoding ascii
} else {
  "FAILED exit=$LASTEXITCODE" | Out-File 'E:\museeee\ace6_download_done.txt' -Encoding ascii
}
