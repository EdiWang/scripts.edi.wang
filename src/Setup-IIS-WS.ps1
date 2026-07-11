Import-Module ServerManager

$features = @(
    "Web-Server",            # IIS Web Server Role
    "Web-Mgmt-Console",      # IIS Management Console
    "Web-Dyn-Compression",   # Dynamic Content Compression

    # Security Features
    "Web-Basic-Auth",        # Basic Authentication
    "Web-Windows-Auth",      # Windows Authentication
    "Web-IP-Security",       # IP and Domain Restrictions
    "Web-Url-Auth",          # URL Authorization
    "Web-CertProvider"       # Centralized SSL Certificate Support
    "Web-Filtering"          # Request Filtering
	# Optional additional security features (uncomment if needed)
    # "Web-Digest-Auth",     # Digest Authentication
    # "Web-Client-Auth",     # Client Certificate Mapping Auth
    # "Web-Cert-Auth",       # Certificate Authentication
)

Install-WindowsFeature -Name $features -IncludeManagementTools

Write-Host "IIS and required features installed successfully."