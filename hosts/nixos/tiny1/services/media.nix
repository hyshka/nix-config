let
  platform = import ../../../../platform.nix;
in
{
  users.groups.mediacenter = {
    gid = platform.ids.mediaGid;
  };

  systemd.tmpfiles.rules = [
    "d /mnt/storage/mediacenter/media 2775 1000 ${toString platform.ids.mediaGid} - -"
    "d /mnt/storage/mediacenter/media/books 2775 1000 ${toString platform.ids.mediaGid} - -"
    "d /mnt/storage/mediacenter/media/audiobooks 2775 1000 ${toString platform.ids.mediaGid} - -"
    "d /mnt/storage/mediacenter/downloads 2775 1000 ${toString platform.ids.mediaGid} - -"
    "d /mnt/storage/mediacenter/media/youtube 2775 1000 ${toString platform.ids.mediaGid} - -"
    "a /mnt/storage/mediacenter/media/books - - - - d:u::rwx,d:g::rwx,d:o::rx,d:m::rwx"
    "a /mnt/storage/mediacenter/media/audiobooks - - - - d:u::rwx,d:g::rwx,d:o::rx,d:m::rwx"
    "a /mnt/storage/mediacenter/media/youtube - - - - d:u::rwx,d:g::rwx,d:o::rx,d:m::rwx"
  ];
}
