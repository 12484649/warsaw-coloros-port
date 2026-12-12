import zipfile
z=zipfile.ZipFile('/mnt/e/museeee/Xiaomi15_ColorOS17.0.0.107_V6.zip')
for i in z.infolist():
    print(i.filename, i.file_size)
